#define _GNU_SOURCE
#include <arpa/inet.h>
#include <netdb.h>
#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

typedef struct {
    atomic_int owners;
    struct addrinfo *addresses;
    char host[256];
} Lookup;

static atomic_uint resolving;

static void release_lookup(Lookup *job) {
    if (atomic_fetch_sub(&job->owners, 1) == 1) {
        if (job->addresses) freeaddrinfo(job->addresses);
        free(job);
    }
}

static void *resolve_host(void *arg) {
    Lookup *job = arg;
    struct addrinfo hints = { .ai_socktype = SOCK_STREAM, .ai_protocol = IPPROTO_TCP };
    struct addrinfo *addresses;
    if (getaddrinfo(job->host, NULL, &hints, &addresses) == 0) job->addresses = addresses;
    release_lookup(job);
    atomic_fetch_sub(&resolving, 1);
    return NULL;
}

static int format_addresses(struct addrinfo *addresses, char *out, size_t size) {
    size_t used = 0;
    if (size > INT32_MAX) return -1;
    for (struct addrinfo *a = addresses; a; a = a->ai_next) {
        if (a->ai_family != AF_INET && a->ai_family != AF_INET6) continue;
        if (used == size || getnameinfo(a->ai_addr, a->ai_addrlen, out + used, (socklen_t)(size - used),
                                        NULL, 0, NI_NUMERICHOST) != 0) return -1;
        used += strlen(out + used);
        out[used++] = '\n';
    }
    return (int)used;
}

int senketsu_rpc_resolve(const char *host, uint64_t until, char *out, size_t size) {
    Lookup *job = calloc(1, sizeof(*job));
    if (!job || strlen(host) >= sizeof(job->host)) {
        free(job);
        return -1;
    }
    strcpy(job->host, host);
    atomic_init(&job->owners, 2);
    pthread_t worker;
    if (atomic_fetch_add(&resolving, 1) >= 64 || pthread_create(&worker, NULL, resolve_host, job) != 0) {
        atomic_fetch_sub(&resolving, 1);
        free(job);
        return -1;
    }
    struct timespec deadline = { until / 1000000000, until % 1000000000 };
    int result = -1;
    if (pthread_clockjoin_np(worker, NULL, CLOCK_MONOTONIC, &deadline) == 0)
        result = format_addresses(job->addresses, out, size);
    else
        pthread_detach(worker);
    release_lookup(job);
    return result;
}

typedef struct {
    SSL *ssl;
    BIO_METHOD *socket;
    size_t retry_size;
    int connected;
} TlsStream;

static int socket_write(BIO *bio, const char *bytes, int size) {
    BIO_clear_retry_flags(bio);
    int fd = -1;
    if (size <= 0 || BIO_get_fd(bio, &fd) < 0) return -1;
    int n = (int)send(fd, bytes, (size_t)size, MSG_NOSIGNAL);
    if (n < 0 && BIO_sock_should_retry(n)) BIO_set_retry_write(bio);
    return n;
}

static int bind_socket(TlsStream *stream, int fd) {
    const BIO_METHOD *base = BIO_s_socket();
    BIO_METHOD *socket = BIO_meth_new(BIO_TYPE_SOCKET, "non-signalling socket");
    stream->socket = socket;
    if (!socket || !BIO_meth_set_create(socket, BIO_meth_get_create(base)) ||
        !BIO_meth_set_destroy(socket, BIO_meth_get_destroy(base)) ||
        !BIO_meth_set_ctrl(socket, BIO_meth_get_ctrl(base)) ||
        !BIO_meth_set_read(socket, BIO_meth_get_read(base)) ||
        !BIO_meth_set_write(socket, socket_write)) return 0;
    BIO *bio = BIO_new(socket);
    if (!bio || BIO_set_fd(bio, fd, BIO_NOCLOSE) != 1) {
        BIO_free(bio);
        return 0;
    }
    SSL_set_bio(stream->ssl, bio, bio);
    return 1;
}

void senketsu_rpc_tls_free(TlsStream *stream) {
    if (stream->connected && !stream->retry_size) SSL_shutdown(stream->ssl);
    SSL_free(stream->ssl);
    BIO_meth_free(stream->socket);
    free(stream);
}

static int load_roots(SSL_CTX *ctx, const char *ca_file) {
    if (!*ca_file)
        return SSL_CTX_load_verify_locations(ctx, X509_get_default_cert_file(), X509_get_default_cert_dir());
    struct stat st;
    return stat(ca_file, &st) == 0 && S_ISREG(st.st_mode) && SSL_CTX_load_verify_file(ctx, ca_file);
}

static int verify_identity(SSL *ssl, const char *host) {
    if (!*host || *host == '.') return 0;
    unsigned char address[16];
    if (inet_pton(AF_INET, host, address) == 1 || inet_pton(AF_INET6, host, address) == 1)
        return X509_VERIFY_PARAM_set1_ip_asc(SSL_get0_param(ssl), host);
    SSL_set_hostflags(ssl, X509_CHECK_FLAG_NEVER_CHECK_SUBJECT | X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
    return SSL_set1_host(ssl, host) && SSL_set_tlsext_host_name(ssl, host);
}

TlsStream *senketsu_rpc_tls_new(int fd, const char *host, const char *ca_file) {
    static const unsigned char h2[] = { 2, 'h', '2' };
    ERR_clear_error();
    TlsStream *stream = calloc(1, sizeof(*stream));
    if (!stream) return NULL;
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    if (ctx && SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION) &&
        SSL_CTX_set_cipher_list(ctx, "ECDHE+AESGCM:ECDHE+CHACHA20") && load_roots(ctx, ca_file))
        stream->ssl = SSL_new(ctx);
    SSL_CTX_free(ctx);
    SSL *ssl = stream->ssl;
    if (!ssl || !verify_identity(ssl, host) || SSL_set_alpn_protos(ssl, h2, sizeof(h2)) != 0 ||
        !bind_socket(stream, fd)) {
        senketsu_rpc_tls_free(stream);
        return NULL;
    }
    SSL_set_verify(ssl, SSL_VERIFY_PEER, NULL);
    SSL_set_options(ssl, SSL_OP_NO_RENEGOTIATION | SSL_OP_NO_COMPRESSION);
    SSL_set_mode(ssl, SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER | SSL_MODE_ENABLE_PARTIAL_WRITE);
    return stream;
}

int senketsu_rpc_tls_connect(TlsStream *stream) {
    SSL *ssl = stream->ssl;
    ERR_clear_error();
    int rc = SSL_connect(ssl);
    if (rc != 1) {
        int error = SSL_get_error(ssl, rc);
        if (error == SSL_ERROR_WANT_READ) return 0;
        if (error == SSL_ERROR_WANT_WRITE) return 2;
        return -1;
    }
    const unsigned char *protocol;
    unsigned int len;
    SSL_get0_alpn_selected(ssl, &protocol, &len);
    if (len != 2 || memcmp(protocol, "h2", 2) != 0 || !SSL_get0_peer_certificate(ssl) ||
        SSL_get_verify_result(ssl) != X509_V_OK) return -1;
    stream->connected = 1;
    return 1;
}

static int io_error(TlsStream *stream, int rc) {
    int error = SSL_get_error(stream->ssl, rc);
    if (error == SSL_ERROR_WANT_READ || error == SSL_ERROR_WANT_WRITE) return 0;
    stream->connected = 0;
    return -1;
}

int64_t senketsu_rpc_tls_read(TlsStream *stream, unsigned char *dst, size_t size) {
    ERR_clear_error();
    size_t n;
    int rc = SSL_read_ex(stream->ssl, dst, size, &n);
    return rc == 1 ? (int64_t)n : io_error(stream, rc);
}

int64_t senketsu_rpc_tls_write(TlsStream *stream, const unsigned char *src, size_t size) {
    if (size < stream->retry_size) return -1;
    if (stream->retry_size) size = stream->retry_size;
    ERR_clear_error();
    size_t n;
    int rc = SSL_write_ex(stream->ssl, src, size, &n);
    stream->retry_size = rc == 1 ? 0 : size;
    return rc == 1 ? (int64_t)n : io_error(stream, rc);
}
