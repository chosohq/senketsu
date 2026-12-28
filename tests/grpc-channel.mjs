import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { createServer, createSecureServer, constants } from 'node:http2'
import { createServer as tcp } from 'node:net'
import { createServer as tls } from 'node:tls'

const dir = process.argv[2]
const cert = readFileSync(`${dir}/server.crt`)
const key = readFileSync(`${dir}/server.key`)
const servers = []
const connections = new Map()
const sessions = new WeakMap()
const sockets = new Set()
let next = 0, cancelled = 0, firstByte, dropped = 0, routed = 0
const tested = new Set()
const listen = async server => {
  servers.push(server)
  server.on('connection', socket => {
    sockets.add(socket)
    socket.on('error', () => {})
    socket.on('close', () => sockets.delete(socket))
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  return server.address().port
}
const frame = value => {
  const bytes = Buffer.alloc(value.length + 5)
  bytes.writeUInt32BE(value.length, 1)
  Buffer.from(value).copy(bytes, 5)
  return bytes
}
const id = n => frame([8, n])
const type = 'type.googleapis.com/common.Id'
const any = [10, type.length, ...Buffer.from(type), 18, 2, 8, 73]
const details = Buffer.from([8, 5, 26, any.length, ...any]).toString('base64')
function rpc(stream, headers) {
  const path = headers[':path']
  const method = path.split('/').at(-1)
  const mode = headers['x-mode'] ?? 'plain'
  const conn = String(sessions.get(stream.session))
  assert.equal(headers[':method'], 'POST')
  assert.equal(headers.te, 'trailers')
  assert.match(path, /^\/(?:base|other|proxy|evict[0-9]+)\/catalog\.v1\.Shelf\/(?:Lookup|List|Count|Echo)$/)
  routed++
  const present = { 'content-type': 'application/grpc', 'x-session': conn, 'x-reply-bin': 'AP8Q' }
  const start = () => {
    if (stream.destroyed || stream.closed || stream.headersSent) return
    stream.respond(present, { waitForTrailers: true })
    stream.on('wantTrailers', () => {
      if (stream.destroyed || stream.closed) return
      const status = mode === 'late' ? { 'grpc-status': '5', 'grpc-message': 'gone%20now', 'grpc-status-details-bin': details } : { 'grpc-status': '0' }
      stream.sendTrailers({ ...status, 'x-finish-bin': 'AQI=', 'x-trailer': 'done' })
    })
  }
  stream.on('error', () => {})
  stream.on('aborted', () => { cancelled++ })
  if (mode === 'metadata') {
    assert.equal(headers['x-tenant'], 'override')
    assert.equal(headers['x-bin'], 'AP8Q')
    assert.equal(headers['x-default'], 'all')
    assert.match(headers['grpc-timeout'], /^[1-9][0-9]{0,7}[HMSmun]$/)
    tested.add(`${stream.session.encrypted ? 'tls' : 'h2c'}:${method}`)
  }
  if (mode === 'no-timeout') assert.equal(headers['grpc-timeout'], undefined)
  if (mode === 'inherited') assert.equal(headers['x-tenant'], 'default')
  let pending = Buffer.alloc(0)
  const frames = []
  stream.on('data', chunk => {
    pending = Buffer.concat([pending, chunk])
    while (pending.length >= 5 && pending.length >= 5 + pending.readUInt32BE(1)) {
      const n = 5 + pending.readUInt32BE(1)
      assert.equal(pending[0], 0)
      const packet = pending.subarray(0, n)
      pending = pending.subarray(n)
      frames.push(packet)
      if (method === 'Echo' && mode !== 'silent') {
        start()
        stream.write(packet)
      }
    }
  })
  stream.on('end', () => {
    if (stream.closed || stream.destroyed || mode === 'silent') return
    assert.equal(pending.length, 0)
    if (path.startsWith('/proxy/')) {
      stream.respond({ ':status': 502, 'content-type': 'text/plain', 'x-proxy': 'yes' })
      stream.end('upstream down\n')
      return
    }
    if (mode === 'drop') { dropped++; stream.session.destroy(); return }
    if (mode === 'reset') { stream.close(constants.NGHTTP2_CANCEL); return }
    if (mode === 'missing') {
      stream.respond({ ...present, 'grpc-status': '5', 'grpc-message': 'not%20here', 'grpc-status-details-bin': details }, { endStream: true })
      return
    }
    const respond = () => {
      if (stream.closed || stream.destroyed) return
      start()
      if (method === 'Lookup') {
        assert.equal(frames.length, 1)
        if (mode === 'bad') stream.write(frame([8, 128]))
        else if (mode !== 'none') stream.write(frames[0])
        if (mode === 'extra') stream.write(frames[0])
      } else if (method === 'Count') {
        if (mode === 'metadata') assert.deepEqual(frames, [id(6), id(4)])
        stream.write(frames.length === 0 ? frame([]) : id(frames.length))
      } else if (method === 'List') {
        assert.equal(frames.length, 1)
        stream.write(id(3))
        if (mode === 'gaps') {
          setTimeout(() => { if (!stream.closed && !stream.destroyed) stream.write(id(2)) }, 95)
          setTimeout(() => { if (!stream.closed && !stream.destroyed) stream.end(id(1)) }, 190)
          return
        }
        stream.write(id(2))
        stream.write(id(1))
      }
      stream.end()
    }
    if (mode === 'slow' || mode === 'no-timeout') setTimeout(respond, 140)
    else respond()
  })
}
const serve = server => {
  server.on('session', session => {
    const n = ++next
    sessions.set(session, n)
    connections.set(n, session)
    session.on('error', () => {})
    session.on('close', () => connections.delete(n))
  })
  server.on('stream', rpc)
  return listen(server)
}

const plain = await serve(createServer())
const secure = await serve(createSecureServer({ cert, key }))
const silent = await listen(tcp(s => s.once('data', data => { firstByte = data[0] })))
const http1 = await listen(tcp(s => s.resume().end('HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\n\r\n')))
const noH2 = await listen(tls({ cert, key, ALPNProtocols: ['http/1.1'] }, s => s.end()))
async function run(mode, ca) {
  const env = { ...process.env }
  delete env.SSL_CERT_FILE
  if (ca) env.SSL_CERT_FILE = ca
  const child = spawn(`${dir}/client`, [mode, plain, secure, silent, http1, noH2], { env, stdio: 'inherit', timeout: 45000 })
  const [code, signal] = await once(child, 'exit')
  assert.equal(code, 0, `${mode} ${signal ?? code}`)
}
try {
  await run('untrusted')
  await run('untrusted', `${dir}/no-such-file`)
  await run('test', `${dir}/ca.crt`)
  assert.equal(firstByte, 0x16)
  assert.equal(dropped, 1)
  assert.equal(tested.size, 8)
  assert.ok(cancelled >= 5, `only ${cancelled} wire cancellations`)
  for (let i = 0; i < 50 && sockets.size; i++) await new Promise(resolve => setTimeout(resolve, 10))
  assert.equal(connections.size, 0)
  assert.equal(sockets.size, 0, `open ports: ${[...sockets].map(s => s.localPort)}`)
  console.log(`gRPC channel: ${routed} RPCs, ${next} h2 sessions, ${cancelled} interrupted, no sockets retained`)
} finally {
  for (const socket of sockets) socket.destroy()
  for (const server of servers) server.close()
}
