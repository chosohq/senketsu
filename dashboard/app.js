"use strict";

const $ = (selector, parent = document) => parent.querySelector(selector);
const $$ = (selector, parent = document) => [...parent.querySelectorAll(selector)];
const escapeChar = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" };
const esc = value => String(value ?? "").replace(/[&<>"']/g, char => escapeChar[char]);
const hash = (...parts) => "#" + parts.map(encodeURIComponent).join("/");
const count = (n, name, plural = name + "s") => `${n} ${n === 1 ? name : plural}`;
const matches = (query, ...values) => values.join(" ").toLowerCase().includes(query.trim().toLowerCase());
const pretty = obj => JSON.stringify(obj, null, 2);
const collate = (a, b) => a.name.localeCompare(b.name);
const paths = {
  home: "M3 10 12 3l9 7v10a1 1 0 0 1-1 1h-5v-8H9v8H4a1 1 0 0 1-1-1Z",
  map: "M3 5 9 3l6 3 6-2v15l-6 2-6-3-6 2ZM9 3v15M15 6v15",
  trace: "M2 12h5l3-10 4 20 3-10h5",
  compass: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM16 8l-2 6-6 2 2-6Z",
  cpu: "M6 5h12a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1ZM9 9h6v6H9ZM9 2v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3M9 19v3m6-3v3",
  database: "M3 5a9 3 0 1 0 18 0A9 3 0 1 0 3 5Zm0 0v14a9 3 0 1 0 18 0V5m0 7a9 3 0 1 1-18 0",
  bucket: "M3 20V5q0-2 2-2h6l3 3h6q1 0 1 2M3 20l3-9h16l-3 9Z",
  radio: "M14 12a2 2 0 1 1-4 0 2 2 0 1 1 4 0ZM8 8a6 6 0 0 0 0 8m8-8a6 6 0 0 1 0 8M5 5a10 10 0 0 0 0 14M19 5a10 10 0 0 1 0 14",
  bolt: "m14 2-12 12h9l-1 8 12-12h-9Z",
  clock: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 6v6l4 2",
  key: "M8 11a7 7 0 1 1 5 5l-2 2H8v3H3v-5ZM16 8l.5.5",
  sliders: "M3 5h4m4 0h10M3 12h11m4 0h3M3 19h6m4 0h8M7 3v4m11 3v4m-9 3v4",
  menu: "M3 6h18M3 12h18M3 18h18",
  moon: "M20 15A9 9 0 0 1 9 3a9 9 0 1 0 11 12Z",
  sun: "M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1",
  panel: "M3 3h18v18H3ZM9 3v18m7-12-3 3 3 3",
  up: "m6 15 6-6 6 6",
  right: "m9 6 6 6-6 6",
  down: "m6 9 6 6 6-6",
  left: "m15 6-6 6 6 6",
  arrow: "M3 12h17m-7-7 7 7-7 7",
  inbound: "M2 12h13m-6-6 6 6-6 6M20 4v16",
  x: "m5 5 14 14M5 19 19 5",
  plus: "M5 12h14M12 5v14",
  minus: "M5 12h14",
  expand: "M14 3h7v7m0-7L14 10M3 14v7h7m-7 0 7-7",
  reload: "M21 4v6h-6M3 20v-6h6M4 9a8.5 8.5 0 0 1 16-1l1 2M3 14l1 2a8.5 8.5 0 0 0 16-1",
  copy: "M10 8h9q2 0 2 2v9q0 2-2 2h-9q-2 0-2-2v-9q0-2 2-2ZM4 16q-2 0-2-2V4q0-2 2-2h10q2 0 2 2",
  download: "M3 15v5h18v-5M12 3v13m-6-6 6 6 6-6",
  filter: "M2 5h20M6 12h12M9 19h6",
  search: "M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0ZM15 15l6 6",
  check: "m4 12 5 5L20 6",
  columns: "M3 3h18v18H3ZM9 3v18m6-18v18",
  table: "M3 4h18v16H3ZM3 10h18M9 4v16",
  terminal: "M3 4h18v16H3Zm4 4 3 3-3 3m5 1h4",
  prompt: "m4 6 6 6-6 6m9 0h7",
  globe: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM2 12h20M12 2q-8 10 0 20 8-10 0-20Z",
  server: "M3 3h18v7H3ZM3 14h18v7H3ZM6 6.5h1M6 17.5h1",
  domain: "M4 8V4h4m8 0h4v4m0 8v4h-4m-8 0H4v-4M7 7h7v7H7Zm4 7v3h6v-6h-3",
  dot: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM12 12h.1",
  play: "M6 4v16l14-8Z",
  pause: "M8 4v16m8-16v16",
  info: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 11v5m0-9v.2",
};
const logo = `<svg aria-hidden="true" class="logo" viewBox="0 0 24 24" fill="currentColor"><path d="M14 0 3 12l8 2-6 10L21 9l-9-2Z"/><path d="m18 1-4 5 6 1Z" opacity=".65"/></svg>`;
const icon = name => `<svg class="icon" aria-hidden="true" viewBox="0 0 24 24"><path d="${paths[name]}"/></svg>`;
const button = (id, name, title, cls = "plain", text = "") =>
  `<button type="button" id="${id}" class="${cls}${text ? "" : " icon-only"}" title="${esc(title)}" aria-label="${esc(title)}">${icon(name)}${esc(text)}</button>`;
const copy = (value, label = "") =>
  `<button type="button" class="${label ? "btn" : "plain"}" data-copy="${esc(value)}" title="${esc(label || "Copy")}" aria-label="${esc(label || "Copy")}">${icon("copy")}${esc(label)}</button>`;
const empty = text => `<div class="empty">${esc(text)}</div>`;
const errorBox = error => `<div class="error" role="alert">${esc(error.message || error)}</div>`;
const option = (value, label, selected) =>
  `<option value="${esc(value)}"${value === selected ? " selected" : ""}>${esc(label)}</option>`;
const search = (id, label, name = "search") =>
  `<label class="search">${icon(name)}<input id="${id}" type="search" placeholder="${esc(label)}" aria-label="${esc(label)}"></label>`;
const segment = (id, labels, selected = 0) =>
  `<div class="segment" id="${id}">${labels.map((label, i) => `<button type="button" aria-pressed="${selected === i}">${label}</button>`).join("")}</div>`;
const header = (title, subtitle, actions = "") =>
  `<header class="page-head"><div><h1>${esc(title)}</h1><div class="muted">${esc(subtitle)}</div></div>${actions}</header>`;
const card = (title, content, action = "") =>
  `<section class="card"><div class="card-head"><h2>${title}</h2>${action}</div>${content}</section>`;
const pageLink = (url, text) => `<a class="link row" href="${url}">${esc(text)}${icon("right")}</a>`;
const kv = pairs => `<dl>${pairs.map(([name, value]) => `<div><dt>${esc(name)}</dt><dd>${esc(value)}</dd></div>`).join("")}</dl>`;
const code = text => `<div class="code"><pre>${esc(text)}</pre>${copy(text)}</div>`;

function onSegment(id, select) {
  const buttons = $$(`#${id} button`);
  buttons.forEach((button, index) => button.addEventListener("click", () => {
    buttons.forEach(item => item.setAttribute("aria-pressed", item === button));
    select(index);
  }));
}

const main = $("#main");
const sidebar = $("#sidebar");
const dialog = $("#dialog");
let noticeTimer;
function notify(message) {
  clearTimeout(noticeTimer);
  const notice = $("#notice");
  notice.textContent = message;
  noticeTimer = setTimeout(() => { notice.textContent = ""; }, 3000);
}

function modal(title, content, cls = "") {
  dialog.className = cls;
  dialog.innerHTML = `<div class="modal-head"><h2 id="dialog-title">${esc(title)}</h2>${button("close", "x", "Close")}</div>${content}`;
  $("#close").addEventListener("click", () => dialog.close());
  dialog.showModal();
}
dialog.addEventListener("close", () => { dialog.replaceChildren(); });

const sections = [
  ["overview", "Overview", "home"],
  ["requests", "Requests", "map"],
  ["traces", "Traces", "trace"],
  ["catalog", "Service Catalog", "compass"],
  ["compute", "Compute", "cpu"],
  ["databases", "Databases", "database", "database"],
  ["buckets", "Buckets", "bucket", "bucket"],
  ["pubsub", "Pub/Sub", "radio", "topic", "subscription"],
  ["caches", "Caches", "bolt", "cache"],
  ["cron", "Cron Jobs", "clock", "cron"],
  ["secrets", "Secrets", "key", "secret"],
  ["config", "Config", "sliders", "config"],
];
const sectionFor = kind => sections.find(section => section.slice(3).includes(kind));
const pageResources = page => catalog.resources.filter(resource => sectionFor(resource.kind)?.[0] === page);
const knownService = name => catalog.services.some(item => item.name === name);
const serviceLink = name => knownService(name)
  ? `<a class="row service" href="${hash("compute", name)}">${icon("server")}${esc(name)}</a>`
  : `<span class="row service">${icon("server")}${esc(name)}</span>`;
const resourceLink = resource => {
  const [page, , symbol] = sectionFor(resource.kind);
  return `<a class="row service" href="${hash(page, resource.name)}">${icon(symbol)}${esc(resource.name)}</a>`;
};
const routeLabel = route => `${route.method} ${route.path}`;
const publicRoutes = () => catalog.services.flatMap(service =>
  service.routes.filter(route => route.public).map(route => ({ ...route, service: service.name })));
let catalog;
let page;
let scope;

async function api(path, body, signal = scope.signal) {
  const response = await fetch(`/dev/${path}`, {
    signal,
    cache: "no-store",
    ...(body && {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Senketsu": "dashboard" },
      body: path.startsWith("cron/") ? "" : JSON.stringify(body),
    }),
  });
  const text = await response.text();
  let result;
  try {
    result = text ? JSON.parse(text) : null;
  } catch {
    if (response.ok && !path.startsWith("cron/")) throw new Error(`Invalid response from /dev/${path}`);
  }
  if (!response.ok || result?.error) throw new Error(result?.error || text || `${response.status} ${response.statusText}`);
  return result;
}

function navigation() {
  const app = esc(catalog.app);
  const links = sections.map(([key, title, symbol], index) => {
    const total = key === "compute" ? catalog.services.length : pageResources(key).length;
    return `${index === 4 ? "<h2>Infrastructure</h2>" : ""}
      <a href="#${key}" title="${title}" aria-label="${title}" ${key === page ? 'aria-current="page"' : ""}>
        ${icon(symbol)}<span>${title}</span>${total ? `<small>${total}</small>` : ""}
      </a>`;
  }).join("");
  sidebar.innerHTML = `<a class="brand" href="#overview" title="${app} · Senketsu">${logo}<strong>${app}</strong></a>
    <div class="environment" title="${esc(location.origin)}"><i class="live"></i><span>local</span></div>
    <nav aria-label="Main">${links}</nav>
    <div class="footer">
      <strong>Senketsu</strong>
      ${button("reload", "reload", "Reload catalog")}
      ${button("theme", document.body.classList.contains("light") ? "sun" : "moon", "Switch theme")}
      ${button("collapse", "panel", "Toggle sidebar")}
    </div>`;
  $("#mobile").innerHTML = `${button("menu", "menu", "Open navigation")}${logo}<strong>${app}</strong>`;
  $("#menu").addEventListener("click", () => mobileNav(true));
  $("#reload").addEventListener("click", () => load());
  $("#theme").addEventListener("click", event => {
    const light = document.body.classList.toggle("light");
    event.currentTarget.innerHTML = icon(light ? "sun" : "moon");
    try { localStorage.setItem("senketsu-theme", light ? "light" : "dark"); } catch {}
  });
  $("#collapse").addEventListener("click", () => document.body.classList.toggle("compact"));
}

function mobileNav(open) {
  document.body.classList.toggle("nav-open", open);
  main.inert = open;
  if (open) $(".brand").focus();
}
$("#backdrop").addEventListener("click", () => mobileNav(false));
sidebar.addEventListener("click", event => { if (event.target.closest("a")) mobileNav(false); });
matchMedia("(max-width: 800px)").addEventListener("change", () => mobileNav(false));
$(".skip").addEventListener("click", event => { event.preventDefault(); main.focus(); });
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && !dialog.open) mobileNav(false);
});
document.addEventListener("click", async event => {
  const copyButton = event.target.closest("[data-copy]");
  if (!copyButton) return;
  try {
    await navigator.clipboard.writeText(copyButton.dataset.copy);
    notify("Copied to clipboard");
  } catch {
    notify("Clipboard access denied");
  }
});

function failure(error) {
  scope?.abort();
  main.innerHTML = `<section class="content">${errorBox(error)}${button("retry", "reload", "Retry", "btn", "Retry")}</section>`;
  $("#retry").addEventListener("click", () => load());
}

async function load() {
  try { document.body.classList.toggle("light", localStorage.getItem("senketsu-theme") === "light"); } catch {}
  try {
    catalog = await api("catalog", undefined, null);
    render();
  } catch (error) {
    failure(error);
  }
}

function render() {
  if (!catalog) return;
  scope?.abort();
  scope = new AbortController();
  if (dialog.open) dialog.close();
  mobileNav(false);
  try {
    const [key, ...params] = location.hash.slice(1).split("/").map(decodeURIComponent);
    const [id, title] = sections.find(section => section[0] === key) || sections[0];
    page = id;
    document.title = `${title} · ${catalog.app} · Senketsu`;
    navigation();
    main.scrollTop = 0;
    main.focus({ preventScroll: true });
    switch (page) {
      case "overview": return overview();
      case "catalog": return serviceCatalog();
      case "compute": return compute(...params);
      case "requests": return requests(...params);
      case "traces": return traces(...params);
      case "databases": return databases(...params);
      default: return infrastructure(title, ...params);
    }
  } catch (error) {
    failure(error);
  }
}

function overview() {
  const metrics = [
    ["compute", "Services", catalog.services.length],
    ["requests", "Public routes", publicRoutes().length],
    ["databases", "Databases", pageResources("databases").length],
    ["cron", "Cron jobs", pageResources("cron").length],
  ];
  main.innerHTML = header(catalog.app, "Local application overview",
    `<a href="#requests" class="btn">${icon("play")} Make request</a>`) +
    `<div class="content">
      <section class="metrics">${metrics.map(([key, title, n]) =>
        `<a class="card" href="#${key}"><span class="row">${icon(sections.find(item => item[0] === key)[2])}${title}</span><strong>${n}</strong></a>`
      ).join("")}</section>
      ${architecturePanel()}
      ${card("Recent traces", '<div id="trace-table"></div>', pageLink("#traces", "All traces"))}
    </div>`;
  architecture(entities(), "domain");
  liveTraces(items => { $("#trace-table").innerHTML = traceTable(items.slice(0, 5)); });
}

function routesTable(routes) {
  if (!routes.length) return empty("No routes declared.");
  return routes.map(route => {
    const call = hash("requests", route.service, route.method, route.path);
    return `<div class="entry"><span class="method">${esc(route.method)}</span><code>${esc(route.path)}</code>
      ${serviceLink(route.service)}
      <span class="pill">${route.public ? "Public" : "Private"}</span>
      ${route.public ? pageLink(call, "Call") : ""}</div>`;
  }).join("");
}

function compute(name) {
  const service = catalog.services.find(item => item.name === name);
  if (!service) {
    main.innerHTML = header("Compute", count(catalog.services.length, "service")) +
      `<div class="content">${card("Services", catalog.services.map(s =>
        `<div class="entry">${serviceLink(s.name)}<span class="muted">${esc(s.description)}</span>
          <span>${esc(s.domain)}</span>${pageLink(hash("compute", s.name), count(s.routes.length, "route"))}</div>`
      ).join("") || empty("No services declared."))}</div>`;
    return;
  }
  const resources = catalog.resources.filter(item => item.service === name);
  main.innerHTML = header(name, service.description, pageLink("#catalog", "Service Catalog")) +
    `<div class="content">
      ${kv([["Domain", service.domain || "No domain"], ["Folder", service.folder || "No folder"]])}
      ${card("Routes", routesTable(service.routes.map(route => ({ ...route, service: name }))))}
      ${card("Calls", service.calls.length ? `<div class="entry">${service.calls.map(serviceLink).join("")}</div>` : empty("No service calls declared."))}
      ${card("Infrastructure", resources.map(resource =>
        `<div class="entry">${resourceLink(resource)}<span class="muted">${esc(resource.kind)}</span></div>`).join("") || empty("No resources declared."))}
    </div>`;
}

function infrastructure(title, selected) {
  const resources = pageResources(page);
  const current = resources.find(item => item.name === selected) || (page === "buckets" ? resources[0] : null);
  main.innerHTML = header(title, count(resources.length, "resource")) +
    `<div class="content">
      ${resources.length ? card(title, resources.map((resource, i) =>
        `<div class="entry${resource === current ? " selected" : ""}">
          ${resourceLink(resource)}
          ${page === "pubsub" ? `<span class="pill">${esc(resource.kind)}</span>` : ""}
          <span class="muted">${esc(resource.kind === "secret" ? "Value hidden" : resource.detail)}</span>
          ${resource.service ? serviceLink(resource.service) : ""}
          ${page === "cron" ? button(`run-${i}`, "play", `Run ${resource.name}`, "btn", "Run now") : ""}
          ${page === "buckets" ? pageLink(hash("buckets", resource.name), "Browse") : ""}
        </div>`).join("")) : empty("No resources of this type declared.")}
      <div id="resource-detail">
        ${current && page !== "buckets" ? kv([["Name", current.name], ["Kind", current.kind], ["Service", current.service],
          ["Detail", current.kind === "secret" ? "Value hidden" : current.detail]]) : ""}
      </div><div id="job-result" aria-live="polite"></div>
    </div>`;
  if (page === "cron") {
    resources.forEach((resource, i) => {
      $(`#run-${i}`).addEventListener("click", async event => {
        const trigger = event.currentTarget;
        const result = $("#job-result");
        result.replaceChildren();
        trigger.disabled = true;
        try {
          await api(`cron/${encodeURIComponent(resource.name)}`, {});
          notify(`Triggered ${resource.name}`);
        } catch (error) {
          if (trigger.isConnected) result.innerHTML = errorBox(error);
        } finally {
          trigger.disabled = false;
        }
      });
    });
  }
  if (page === "buckets" && resources.length) {
    const bucket = current;
    const detail = $("#resource-detail");
    const browse = async () => {
      detail.innerHTML = card(esc(bucket.name), '<div id="objects"></div>', button("reload-bucket", "reload", "Reload objects"));
      $("#reload-bucket").addEventListener("click", browse);
      const objects = $("#objects");
      try {
        const items = await api(`buckets/${encodeURIComponent(bucket.name)}`);
        objects.innerHTML = items.map(item =>
          `<div class="entry"><code>${esc(item.key)}</code><span class="muted">${esc(item.size)} bytes</span>${copy(item.key)}</div>`
        ).join("") || empty("This bucket is empty.");
      } catch (error) {
        objects.innerHTML = errorBox(error);
      }
    };
    browse();
  }
}

function entities() {
  const services = [...catalog.services].sort(collate);
  const routes = publicRoutes();
  if (routes.length) services.unshift({
    name: "api", gateway: true, routes, domain: "", folder: "",
    calls: [...new Set(routes.map(route => route.service))],
  });
  return services;
}

function grouped(services, by) {
  const groups = new Map();
  for (const service of services) {
    const key = service[by] || "";
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(service);
  }
  return [...groups].map(([name, members]) => ({ name, members }))
    .sort((a, b) => !a.name - !b.name || collate(a, b));
}

function serviceCatalog() {
  const groupOptions = ["Domains", "Folders", "None"];
  const services = entities();
  const types = ["Services", "Gateways", "Public routes", "No public routes"];
  main.innerHTML = header("Service Catalog", "Services, gateways and routes") +
    `<div class="content">
      <div class="toolbar">
        ${search("filter", "Filter", "filter")}
        <label class="filter-by btn">${icon("plus")}<span id="filter-label">Add filter</span>
          <select id="filter-type" aria-label="Add filter">${["All types", ...types].map((type, i) => option(i, type)).join("")}</select>
        </label>
        <div class="row push"><span class="muted">Group by</span>${segment("group", groupOptions)}</div>
      </div>
      <div id="directory"></div>
      <div id="diagram"></div>
    </div>`;
  let group = 0;
  const expanded = new Set([""]);
  const listing = $("#directory");
  const serviceRow = (service, nested) => {
    const tag = service.gateway ? "button" : "a";
    const link = service.gateway ? 'id="gateway-link"' : `href="${hash("compute", service.name)}"`;
    return `<${tag} class="catalog-row${nested ? " nested" : ""}" ${link}>
      <span></span>
      <span class="row">${icon(service.gateway ? "inbound" : "server")}${esc(service.name)}${service.gateway ? '<span class="pill">Gateway</span>' : ""}</span>
      <span class="muted truncate">${service.gateway ? `→ ${esc(service.calls.join(", "))}` : esc(service.description)}</span>
      <span></span><span>${service.routes.length}</span>
    </${tag}>`;
  };
  function update() {
    const filter = Number($("#filter-type").value);
    $("#filter-label").textContent = types[filter - 1] || "Add filter";
    const visible = services.filter(service => {
      if (filter === 1 && service.gateway || filter === 2 && !service.gateway) return false;
      if (filter > 2 && (service.gateway || service.routes.some(route => route.public) !== (filter === 3))) return false;
      return matches($("#filter").value, service.name, service.description, service.domain, service.folder,
        ...service.calls, ...service.routes.map(routeLabel));
    });
    const by = ["domain", "folder", null][group];
    const groups = grouped(visible, by);
    const amounts = [];
    if (by) amounts.push(count(groups.filter(g => g.name).length, by));
    amounts.push(count(visible.filter(s => !s.gateway).length, "service"));
    if (visible.some(s => s.gateway)) amounts.push("1 gateway");
    const rows = groups.map(({ name, members }, i) => {
      if (!by) return members.map(service => serviceRow(service, false)).join("");
      const open = expanded.has(name);
      const description = name ? members.map(s => s.description).filter(Boolean).join(" · ") : "";
      return `<button class="catalog-row group${name ? "" : " untitled"}" data-group="${i}" aria-expanded="${open}">
        ${icon(open ? "down" : "right")}
        <span class="row">${name ? `${icon(by === "domain" ? "domain" : "bucket")}<strong>${esc(name)}</strong>` : `No ${by}`}</span>
        <span class="muted truncate" title="${esc(description)}">${esc(description)}</span>
        <span>${members.filter(s => !s.gateway).length}</span>
        <span>${name ? members.reduce((total, s) => total + s.routes.length, 0) : ""}</span>
      </button>${open ? members.map(service => serviceRow(service, true)).join("") : ""}`;
    }).join("");
    listing.innerHTML = card(`${by ? groupOptions[group] : "Services"} <small>${amounts.join(" · ")}</small>`,
      `<div class="scroll-x"><div class="catalog-grid">
        <div class="catalog-row labels"><span></span><span>Name</span><span>Description</span><span>Services</span><span>Endpoints/Routes</span></div>
        ${rows || empty("No matching services.")}
      </div></div>`);
    $$("[data-group]", listing).forEach(row => row.addEventListener("click", () => {
      const name = groups[row.dataset.group].name;
      if (expanded.has(name)) expanded.delete(name);
      else expanded.add(name);
      update();
      $(`[data-group="${row.dataset.group}"]`).focus({ preventScroll: true });
    }));
    $("#gateway-link")?.addEventListener("click", gateway);
    $("#diagram").innerHTML = visible.length ? architecturePanel() : "";
    if (visible.length) architecture(visible, by);
  }
  onSegment("group", index => { group = index; update(); });
  $("#filter").addEventListener("input", update);
  $("#filter-type").addEventListener("change", update);
  update();
}

function gateway() {
  modal("api · Gateway", `<div class="modal-body">${routesTable(publicRoutes())}</div>`);
}

function architecturePanel() {
  return `<details class="card" open>
    <summary class="card-head">${icon("down")}<h2>Architecture</h2></summary>
    <div id="canvas" class="canvas"></div>
  </details>`;
}

function graphLayout(services, by) {
  const nodes = grouped(services, by).flatMap(({ name, members }) =>
    name ? [{ name, members }] : members.map(item => ({ name: "", members: [item] })));
  const owners = new Map();
  for (const node of nodes) {
    node.width = node.name ? 220 : 160;
    node.height = node.name ? 52 + node.members.length * 36 : 30;
    node.calls = new Set();
    node.gateway = !!node.members[0].gateway;
    for (const service of node.members) if (!service.gateway) owners.set(service.name, node);
  }
  for (const node of nodes) {
    for (const name of node.members.flatMap(member => member.calls)) {
      const target = owners.get(name);
      if (target && target !== node) node.calls.add(target);
    }
  }
  const gateway = nodes.find(node => node.gateway);
  const depth = new Map();
  if (gateway) depth.set(gateway, 0);
  for (const [node, level] of depth) {
    for (const target of node.calls) if (!depth.has(target)) depth.set(target, level + 1);
  }
  const degree = new Map(nodes.map(item => [item, nodes.filter(node => node.calls.has(item)).length]));
  const priority = (a, b) => (depth.get(a) ?? Infinity) - (depth.get(b) ?? Infinity) ||
    degree.get(a) - degree.get(b) || collate(a.members[0], b.members[0]);
  const layers = [];
  const rest = new Set(nodes);
  while (rest.size) {
    const incoming = new Map([...rest].map(node => [node, 0]));
    for (const node of rest) {
      for (const target of node.calls) {
        if (!rest.has(target) || (target.calls.has(node) && priority(node, target) > 0)) continue;
        incoming.set(target, incoming.get(target) + 1);
      }
    }
    let layer = rest.has(gateway) ? [gateway] : [...rest].filter(node => !incoming.get(node));
    if (!layer.length) layer = [[...rest].sort((a, b) => incoming.get(a) - incoming.get(b) || priority(a, b))[0]];
    layer.sort((a, b) => a.height - b.height);
    layers.push(layer);
    for (const node of layer) rest.delete(node);
  }
  let width = 0;
  let height = 0;
  layers.forEach((layer, rank) => {
    const column = Math.max(...layer.map(node => node.width));
    let top = -(layer.reduce((total, node) => total + node.height + 28, -28)) / 2;
    height = Math.max(height, -top * 2);
    for (const node of layer) {
      node.x = width;
      node.y = top;
      node.rank = rank;
      top += node.height + 28;
    }
    width += column + 40;
  });
  const edges = [];
  for (const source of nodes) {
    for (const target of source.calls) {
      const reverse = source.rank > target.rank;
      const both = target.calls.has(source);
      if (both && reverse) continue;
      edges.push({ from: reverse ? target : source, to: reverse ? source : target, reverse, both, gateway: source.gateway });
    }
  }
  return { nodes, edges, width: width - 40, height };
}

function drawGraph(layout, marker) {
  const { nodes, edges, height } = layout;
  function linkPoint(node, edge, key) {
    const side = edges.filter(e => e[key] === node);
    return node.y + node.height * (side.indexOf(edge) + 1) / (side.length + 1);
  }
  let lane = 0;
  const links = edges.map(edge => {
    const { from, to, both, reverse } = edge;
    const x1 = from.x + from.width;
    const x2 = to.x;
    const y1 = linkPoint(from, edge, "from");
    const y2 = linkPoint(to, edge, "to");
    let d;
    if (to.rank - from.rank > 1) {
      const top = -height / 2 - 22 - (lane++ * 10);
      d = `M${x1} ${y1}h10q6 0 6 -6V${top + 6}q0 -6 6 -6H${x2 - 22}q6 0 6 6V${y2 - 6}q0 6 6 6H${x2}`;
    } else {
      const bend = Math.sign(y2 - y1) * Math.min(6, Math.abs(y2 - y1) / 2);
      d = `M${x1} ${y1}H${x2 - 26}q6 0 6 ${bend}V${y2 - bend}q0 ${bend} 6 ${bend}H${x2}`;
    }
    return `<path class="edge" d="${d}" ${edge.gateway ? 'stroke-dasharray="2 3"' : ""}
      ${both || reverse ? `marker-start="url(#${marker})"` : ""} ${!reverse ? `marker-end="url(#${marker})"` : ""}/>`;
  }).join("");
  const label = name => esc(name.length > 21 ? name.slice(0, 19) + "…" : name);
  const boxes = nodes.map(node => {
    const { x, y, name, width, height, members } = node;
    const rows = members.map((member, i) => {
      const title = member.gateway ? "api · Gateway" : member.name;
      const open = member.gateway ? '<g role="button" tabindex="0" class="node gateway">' :
        `<a class="node" href="${hash("compute", member.name)}">`;
      return `${open}<title>${esc(title)}</title>
        <g transform="translate(${name ? `16 ${44 + i * 36}` : "0 0"})">
          <rect class="${name ? "member" : "single"}" width="${width - (name ? 32 : 0)}" height="30" rx="5"/>
          <text x="12" y="19">${member.gateway ? "⇥ " : ""}${label(member.name)}${name ? `<tspan dx="5">${member.routes.length}</tspan>` : ""}</text>
          ${member.gateway ? '<rect class="single" x="98" y="7" width="52" height="16" rx="8"/><text class="tag" x="104" y="18">Gateway</text>' : ""}
        </g>${member.gateway ? "</g>" : "</a>"}`;
    }).join("");
    return `<g transform="translate(${x} ${y})">
      ${name ? `<rect class="area" width="${width}" height="${height}" rx="10"/>
        <text class="domain" x="20" y="28">${label(name)} <tspan dx="4">${members.length}</tspan></text>` : ""}
      ${rows}</g>`;
  }).join("");
  return `<defs><marker id="${marker}" viewBox="0 0 8 8" markerWidth="8" markerHeight="8" orient="auto-start-reverse" refX="8" refY="4">
    <path d="M0 0L8 4 0 8Z"/></marker></defs><g class="world">${links}${boxes}</g>`;
}

function architecture(services, by, fullscreen = false) {
  const frame = $(fullscreen ? "#wide-canvas" : "#canvas");
  if (!services.length) { frame.innerHTML = empty("No services declared."); return; }
  const layout = graphLayout(services, by);
  const marker = fullscreen ? "full-arrow" : "edge-arrow";
  frame.innerHTML = `<svg class="graph" tabindex="0" aria-label="Service dependencies. Use arrow keys to pan and plus or minus to zoom.">${drawGraph(layout, marker)}</svg>
    ${fullscreen ? "" : button("expand", "expand", "Fullscreen architecture", "btn")}
    <div class="legend"><span>API call</span><span>Calls both ways</span><span>Gateway route</span></div>
    <div class="zoom">${button(marker + "-out", "minus", "Zoom out")}<button class="reset" title="Fit to view" aria-label="Fit to view"></button>${button(marker + "-in", "plus", "Zoom in")}</div>`;
  const svg = $(".graph", frame);
  const world = $(".world", frame);
  let scale, x, y;
  function paint() {
    world.setAttribute("transform", `translate(${x} ${y}) scale(${scale})`);
    $(".reset", frame).textContent = `${Math.round(scale * 100)}%`;
  }
  function fit(auto = false) {
    const w = frame.clientWidth;
    const h = frame.clientHeight;
    if (!w || !h) return;
    const graph = world.getBBox();
    scale = Math.min(1.15, w * .91 / layout.width, Math.max(1, h - 88) / graph.height);
    if (auto) scale = Math.max(.73, scale);
    x = Math.max(12, (w - layout.width * scale) / 2);
    y = Math.max(36 - graph.y * scale, Math.min(h / 2, h - 48 - (graph.y + graph.height) * scale));
    paint();
  }
  function zoom(factor, cx = frame.clientWidth / 2, cy = frame.clientHeight / 2) {
    const next = Math.max(.05, Math.min(4, scale * factor));
    x = cx - (cx - x) * next / scale;
    y = cy - (cy - y) * next / scale;
    scale = next;
    paint();
  }
  const observer = new ResizeObserver(() => fit(true));
  observer.observe(frame);
  const disconnect = () => observer.disconnect();
  if (fullscreen) dialog.addEventListener("close", disconnect, { once: true });
  else {
    const cleanup = new MutationObserver(() => {
      if (frame.isConnected) return;
      disconnect();
      cleanup.disconnect();
    });
    cleanup.observe(main, { childList: true, subtree: true });
  }
  $(".reset", frame).addEventListener("click", () => fit());
  $(`#${marker}-in`, frame).addEventListener("click", () => zoom(1.2));
  $(`#${marker}-out`, frame).addEventListener("click", () => zoom(1 / 1.2));
  $("#expand", frame)?.addEventListener("click", () => {
    modal("Architecture", '<div id="wide-canvas" class="canvas"></div>', "wide");
    architecture(services, by, true);
  });
  let drag;
  svg.addEventListener("pointerdown", event => {
    if (event.button !== 0) return;
    drag = { x: event.clientX - x, y: event.clientY - y };
  });
  svg.addEventListener("pointermove", event => {
    if (!drag || !event.buttons) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    if (Math.hypot(dx - x, dy - y) < 3) return;
    svg.setPointerCapture(event.pointerId);
    x = dx;
    y = dy;
    paint();
  });
  for (const type of ["pointercancel", "pointerup", "pointerleave"]) svg.addEventListener(type, () => { drag = null; });
  svg.addEventListener("wheel", event => {
    if (!fullscreen && !event.ctrlKey && !event.metaKey) return;
    event.preventDefault();
    zoom(event.deltaY > 0 ? .9 : 1.1, event.offsetX, event.offsetY);
  }, { passive: false });
  svg.addEventListener("keydown", event => {
    switch (event.key) {
      case "ArrowLeft": x += 24; break;
      case "ArrowRight": x -= 24; break;
      case "ArrowUp": y += 24; break;
      case "ArrowDown": y -= 24; break;
      case "+": case "=": zoom(1.2); break;
      case "-": zoom(1 / 1.2); break;
      case "Enter": if (event.target.closest(".gateway")) gateway(); else return; break;
      default: return;
    }
    event.preventDefault();
    paint();
  });
  $(".gateway", frame)?.addEventListener("click", gateway);
}

function requests(service, method, path) {
  const routes = publicRoutes();
  const heading = header("Requests", count(routes.length, "public route"));
  if (!routes.length) {
    main.innerHTML = heading + empty("No public routes declared.");
    return;
  }
  const index = routes.findIndex(route => route.service === service && route.method === method && route.path === path);
  const route = routes[index < 0 ? 0 : index];
  const hasBody = !["HEAD", "GET"].includes(route.method);
  const body = route.path === "/orders" && route.method === "POST" ? pretty({ shopper: "", total: 0, currency: "" }) : "{}";
  main.innerHTML = heading + `<div class="content">
    <div class="toolbar">
      <select aria-label="Endpoint" id="endpoint" class="mono">${routes.map((item, i) =>
        option(i, `${item.service} · ${routeLabel(item)}`, index)).join("")}</select>
      ${serviceLink(route.service)}
    </div>
    <form id="request">
      <div class="row"><span class="method">${esc(route.method)}</span>
        <input id="path" class="mono" aria-label="Request path" required value="${esc(route.path)}">
        <button class="btn primary">${icon("play")}Send</button>
      </div>
      ${hasBody ? `<label>Body <small>application/json</small><textarea id="body" rows="8" spellcheck="false">${esc(body)}</textarea></label>` : ""}
    </form>
    ${card("Response", `<div id="response" aria-live="polite">${empty("Send a request to see its response.")}</div>`, pageLink("#traces", "Traces"))}
  </div>`;
  $("#endpoint").addEventListener("change", event => {
    const item = routes[event.target.value];
    location.hash = hash("requests", item.service, item.method, item.path);
  });
  $("#request").addEventListener("submit", async event => {
    event.preventDefault();
    const output = $("#response");
    const send = $("#request button");
    send.disabled = true;
    try {
      const url = new URL($("#path").value, location.origin);
      if (url.origin !== location.origin || /^\/dev(?:\/|$)/.test(url.pathname)) {
        throw new Error("Use an application path on this server.");
      }
      const json = $("#body")?.value;
      if (json) JSON.parse(json);
      output.innerHTML = empty("Sending…");
      const start = performance.now();
      const response = await fetch(url, {
        method: route.method,
        headers: json ? { "Content-Type": "application/json" } : {},
        body: json,
        signal: scope.signal,
        redirect: "error",
        cache: "no-store",
      });
      let text = await response.text();
      const elapsed = duration((performance.now() - start) * 1000);
      if (response.headers.get("content-type")?.includes("json") && text) {
        try { text = pretty(JSON.parse(text)); } catch {}
      }
      output.innerHTML = `<div class="entry">${statusTag(response.status)} ${esc(response.statusText)}
        <span class="muted">${elapsed}</span></div>${text ? code(text) : empty("Empty response.")}`;
    } catch (error) {
      output.innerHTML = errorBox(error);
    } finally {
      send.disabled = false;
    }
  });
}

function duration(us) {
  if (!us) return "0s";
  if (us < 1000) return `${Math.round(us)}µs`;
  if (us < 1000000) return `${Number((us / 1000).toPrecision(3))}ms`;
  return `${Number((us / 1000000).toPrecision(3))}s`;
}

function ago(ms) {
  const seconds = Math.floor((Date.now() - ms) / 1000);
  if (seconds < 1) return "just now";
  if (seconds < 60) return count(seconds, "second") + " ago";
  if (seconds < 3600) return count(Math.floor(seconds / 60), "minute") + " ago";
  if (seconds < 86400) return count(Math.floor(seconds / 3600), "hour") + " ago";
  return new Date(ms).toLocaleDateString();
}

const statusTag = status => `<span class="status${status >= 400 ? " bad" : ""}">${esc(status)}</span>`;
const time = ms => new Date(ms).toTimeString().slice(0, 8) + "." + String(ms % 1000).padStart(3, "0");

function stitchTraces(entries) {
  const groups = new Map();
  for (const entry of entries) {
    if (!groups.has(entry.id)) groups.set(entry.id, []);
    groups.get(entry.id).push(entry);
  }
  return Array.from(groups.values(), group => {
    if (group.length === 1) return group[0];
    group.sort((a, b) => a.started_ms - b.started_ms);
    const root = group.find(entry => !entry.spans[0]?.parent) || group[0];
    const start = group[0].started_ms;
    const spans = group.flatMap(entry => entry.spans.map(span => ({
      ...span, start_us: (entry.started_ms - start) * 1000 + span.start_us,
    })));
    const end = spans.reduce((max, span) => Math.max(max, span.start_us + span.duration_us), root.duration_us);
    return {
      ...root, spans, started_ms: start, duration_us: end, request_us: root.duration_us,
      segment_errors: group.filter(entry => entry !== root && entry.status >= 400).length,
    };
  });
}

function traceTable(items) {
  if (!items.length) return empty("No traces to show.");
  return `<div class="scroll-x"><div class="trace-grid">
    <div class="trace-line labels"><span>Request</span><span>Service</span><span>Status</span><span>Duration</span><span>Spans</span><span>Started</span></div>
    ${items.map(trace => `<a class="trace-line" href="${hash("traces", trace.id)}">
      <code class="truncate">${esc(routeLabel(trace))}</code><span class="truncate">${esc(trace.service)}</span>
      <span>${statusTag(trace.status)}${trace.segment_errors ? ` <span class="status bad" title="Downstream errors">!</span>` : ""}</span><span>${duration(trace.duration_us)}</span><span>${trace.spans.length}</span>
      <span class="muted" title="${time(trace.started_ms)}">${ago(trace.started_ms)}</span>
    </a>`).join("")}
  </div></div>`;
}

function liveTraces(update) {
  const { signal } = scope;
  let paused = false;
  let pending = false;
  async function fetchTraces() {
    if (pending || paused || document.hidden) return;
    pending = true;
    try {
      const traces = await api("traces", undefined, signal);
      if (signal.aborted || paused) return;
      const table = $("#trace-table");
      const selected = table.contains(document.activeElement) && document.activeElement.href;
      const left = $(".scroll-x", table)?.scrollLeft;
      update(stitchTraces(traces));
      if (selected) $$("a", table).find(link => link.href === selected)?.focus({ preventScroll: true });
      if (left && $(".scroll-x", table)) $(".scroll-x", table).scrollLeft = left;
    } catch (error) {
      if (!signal.aborted) $("#trace-table").innerHTML = errorBox(error);
    } finally {
      pending = false;
    }
  }
  $("#live")?.addEventListener("click", event => {
    paused = !paused;
    event.currentTarget.innerHTML = paused ? `${icon("play")}Resume` : `${icon("pause")}Pause`;
    if (!paused) fetchTraces();
  });
  const timer = setInterval(fetchTraces, 4000);
  signal.addEventListener("abort", () => clearInterval(timer));
  document.addEventListener("visibilitychange", fetchTraces, { signal });
  fetchTraces();
}

async function traces(id) {
  if (id) {
    const { signal } = scope;
    main.innerHTML = empty("Loading trace…");
    try {
      const entries = await api("traces");
      if (signal.aborted) return;
      const trace = stitchTraces(entries.filter(item => item.id === id))[0];
      if (!trace) main.innerHTML = header("Trace unavailable", "This trace is no longer in the local history.", pageLink("#traces", "All traces"));
      else traceDetail(trace);
    } catch (error) {
      if (!signal.aborted) failure(error);
    }
    return;
  }
  main.innerHTML = header("Traces", "Local request history", '<button id="live" class="btn">' + icon("pause") + "Pause</button>") +
    `<div class="content">
      <div class="toolbar">
        ${search("trace-search", "Filter traces", "filter")}
        <select id="service" aria-label="Service"><option value="">All services</option>${catalog.services.map(s => option(s.name, s.name)).join("")}</select>
        <select id="status" aria-label="Status"><option value="">All statuses</option><option value="ok">Successful</option><option value="error">Errors</option></select>
      </div>
      <section id="trace-table" class="card"></section>
    </div>`;
  let items = [];
  function filter() {
    const service = $("#service").value;
    const status = $("#status").value;
    const query = $("#trace-search").value;
    $("#trace-table").innerHTML = traceTable(items.filter(trace =>
      (!service || service === trace.service || trace.spans.some(span => span.service === service)) &&
      (!status || (status === "error") === (trace.status >= 400 || !!trace.segment_errors)) &&
      matches(query, routeLabel(trace), trace.id, trace.service, trace.status, ...trace.spans.map(span => span.name))));
  }
  for (const input of $$(".toolbar input, .toolbar select", main)) input.addEventListener("input", filter);
  liveTraces(entries => { items = entries; filter(); });
}

function spanIcon(span) {
  let type = sectionFor(span.kind)?.[2] || "dot";
  if (/sql|postgres|database|^db/i.test(span.kind)) type = "database";
  else if (/pubsub|consumer|producer/i.test(span.kind)) type = "radio";
  else if (/http|rpc|request|route|server|api/i.test(span.kind)) type = "globe";
  return type;
}

function traceDetail(trace) {
  const spans = trace.spans;
  const clock = Math.max(1, trace.duration_us, ...spans.map(span => span.start_us + span.duration_us));
  const prompt = `Analyze this Senketsu trace, identify any errors or bottlenecks, and suggest next steps.\n\n${pretty(trace)}`;
  const logs = spans.filter(span => span.kind === "log");
  main.innerHTML = `<header class="page-head trace-head">
    <div>
      <div class="crumb row"><a href="#traces">Traces</a>${icon("right")}<code>${esc(trace.id.slice(0, 8))}…</code>${copy(trace.id)}</div>
      <div class="trace-title"><h1 class="mono">${esc(routeLabel(trace))}</h1><code>${esc(trace.status)}</code>
        ${trace.request_us === undefined ? `<code>${duration(trace.duration_us)}</code>` :
          `<span>Response <code>${duration(trace.request_us)}</code></span><span>End to end <code>${duration(trace.duration_us)}</code></span>`}
        <span>${time(trace.started_ms)}</span>
        <span>${ago(trace.started_ms)}</span><span>${count(spans.length, "span")}</span>
      </div>
    </div>
    <button class="btn" data-copy="${esc(prompt)}">${icon("prompt")}Copy agent prompt</button>
  </header>
  <div class="trace-split"><div class="content">
    <div class="card scroll-x">
      <div class="waterfall">
        <div class="span-line">
          <span>Span</span><span>Service</span><span>Duration</span><span>Start</span>
          <div class="ticks"><small>${duration(clock / 4)}</small><small>${duration(clock * .75)}</small></div>
        </div>
        <div id="spans"></div>
      </div>
    </div>
    <section class="logs"><h2>Logs <small>${logs.length}</small></h2>
      ${logs.length ? logs.map(log => code(log.detail || log.name)).join("") : empty("No logs in this trace.")}
    </section>
  </div><section id="inspector"></section></div>`;
  if (!spans.length) { $("#spans").innerHTML = empty("No recorded spans."); return; }
  const children = new Map();
  for (const span of spans) {
    if (!children.has(span.parent)) children.set(span.parent, []);
    children.get(span.parent).push(span);
  }
  const ordered = [];
  const visited = new Set();
  function visit(span, depth) {
    if (visited.has(span)) return;
    visited.add(span);
    ordered.push({ span, depth });
    children.get(span.id)?.forEach(child => visit(child, depth + 1));
  }
  children.get("")?.forEach(root => visit(root, 0));
  spans.forEach(span => visit(span, 0));
  const collapsed = new Set();
  let current = ordered.findIndex(item => !item.span.ok);
  if (current < 0) current = 0;
  let visible;
  function waterfall() {
    let hiddenBelow = Infinity;
    visible = [];
    $("#spans").innerHTML = ordered.map(({ span, depth }, index) => {
      if (depth > hiddenBelow) return "";
      const closed = collapsed.has(span.id);
      hiddenBelow = closed ? depth : Infinity;
      visible.push(index);
      const symbol = spanIcon(span);
      const length = Math.max(span.duration_us / clock * 100, 2);
      const offset = Math.min(span.start_us / clock * 100, 100 - length);
      const toggle = children.has(span.id)
        ? `<button class="plain branch" aria-label="${closed ? "Expand" : "Collapse"} ${esc(span.name)}" aria-expanded="${!closed}">${icon(closed ? "right" : "down")}</button>`
        : '<span class="spacer"></span>';
      return `<div class="span-line type-${symbol}${span.ok ? "" : " failed"}" data-span="${index}">
        <div class="row">${'<i class="indent"></i>'.repeat(Math.min(7, depth))}${toggle}
          <button class="span-name" title="${esc(span.name)}">${icon(symbol)}<code class="truncate">${esc(span.name)}</code></button>
        </div>
        <span class="truncate" title="${esc(span.service)}">${esc(span.service)}</span>
        <span>${duration(span.duration_us)}</span><span class="muted">${span.start_us ? "+" : ""}${duration(span.start_us)}</span>
        <div class="bars"><svg aria-hidden="true" width="100%" height="8"><rect x="${offset}%" rx="4" width="${length}%" height="8"/></svg></div>
      </div>`;
    }).join("");
    if (!visible.includes(current)) current = 0;
    inspect(current);
  }
  function inspect(index) {
    current = index;
    $("#spans .selected")?.classList.remove("selected");
    $(`[data-span="${index}"]`).classList.add("selected");
    const { span } = ordered[index];
    const resource = catalog.resources.find(item => item.name === span.resource && item.service === span.service)
      || catalog.resources.find(item => item.name === span.resource);
    const symbol = spanIcon(span);
    const position = visible.indexOf(index);
    $("#inspector").innerHTML = `<div class="span-summary type-${symbol}">
      <div class="row muted"><span class="status${span.ok ? "" : " bad"}">${span.ok ? "OK" : "ERROR"}</span> +${duration(span.start_us)}
        <div class="row push">${button("prev-span", "up", "Previous span")}${button("next-span", "down", "Next span")}</div>
      </div>
      <h2>${icon(symbol)}${esc(span.name)}</h2>
      <div class="muted">${duration(span.duration_us)} &nbsp;·&nbsp; ${esc(span.kind)}</div>
      <div class="chips">
        ${span.service ? `<a class="pill" ${knownService(span.service) ? `href="${hash("compute", span.service)}"` : ""}>${icon("server")}Service <code>${esc(span.service)}</code></a>` : ""}
        ${resource ? `<a class="pill" href="${hash(sectionFor(resource.kind)[0], resource.name)}">${icon(sectionFor(resource.kind)[2])}${esc(resource.kind)} <code>${esc(resource.name)}</code></a>` : ""}
      </div>
    </div>
    <div class="inspector-body">
      ${span.detail ? `<h2>${symbol === "database" ? "Query" : "Detail"}</h2>${code(span.detail)}` : ""}
      <div class="toolbar"><h2>Attributes</h2>${segment("attributes", ["Span", "Resource", "JSON"])}</div>
      <div id="properties"></div>
    </div>`;
    $("#prev-span").disabled = position === 0;
    $("#next-span").disabled = position === visible.length - 1;
    for (const [key, step] of [["prev-span", -1], ["next-span", 1]]) {
      $(`#${key}`).addEventListener("click", () => {
        inspect(visible[position + step]);
        $("#spans .selected").scrollIntoView({ block: "nearest" });
        $(`#${key}`).focus({ preventScroll: true });
      });
    }
    function attributes(tab) {
      const info = [["service.name", span.service], ["span.kind", span.kind], ["span.id", span.id]];
      if (span.parent) info.push(["parent.id", span.parent]);
      if (span.resource) info.push(["resource.name", span.resource]);
      const metadata = resource ? kv([["Name", resource.name], ["Kind", resource.kind], ["Service", resource.service]]) :
        span.resource ? kv([["Name", span.resource]]) : empty("No resource on this span.");
      $("#properties").innerHTML = tab === 0 ? kv(info) : tab === 1 ? metadata : code(pretty(span));
    }
    onSegment("attributes", attributes);
    attributes(0);
  }
  $("#spans").addEventListener("click", event => {
    const row = event.target.closest("[data-span]");
    if (!row) return;
    const index = Number(row.dataset.span);
    if (!event.target.closest(".branch")) {
      inspect(index);
      if (matchMedia("(max-width: 1199px)").matches) $("#inspector").scrollIntoView({ block: "nearest" });
      return;
    }
    const id = ordered[index].span.id;
    if (collapsed.has(id)) collapsed.delete(id);
    else collapsed.add(id);
    current = index;
    waterfall();
    $(`[data-span="${index}"] .branch`).focus({ preventScroll: true });
  });
  waterfall();
}

function databases(name) {
  const databases = pageResources("databases");
  const heading = header("Databases", count(databases.length, "database"));
  if (!databases.length) {
    main.innerHTML = heading + empty("No databases declared.");
    return;
  }
  const resource = databases.find(item => item.name === name) || databases[0];
  const database = resource.name;
  main.innerHTML = heading + `<div class="db-head">
    <select class="mono" id="database" aria-label="Database">${databases.map(db => option(db.name, db.name, database)).join("")}</select>
    ${segment("db-tab", ["Overview", "Explorer"], 1)}
    <div class="push">${copy(database, "Copy database name")}</div>
  </div>
  <div id="db-overview" class="content" hidden>
    ${kv([["Database", database], ["Service", resource.service], ["Detail", resource.detail]])}
    ${serviceLink(resource.service)}
  </div>
  <div class="explorer">
    <aside class="tables">
      <button id="sql" class="row" title="SQL console">${icon("terminal")}SQL console</button>
      <div class="table-list">
        <div class="row muted">public${button("reload-tables", "reload", "Reload tables", "plain push")}</div>
        ${search("table-search", "Search tables")}
        <div id="tables"></div>
      </div>
    </aside>
    <section id="workspace"></section>
  </div>`;
  $("#database").addEventListener("change", event => { location.hash = hash("databases", event.target.value); });
  onSegment("db-tab", tab => {
    $("#db-overview").hidden = tab !== 0;
    $(".explorer").hidden = tab !== 1;
  });

  const workspace = $("#workspace");
  const tablesPane = $("#tables");
  const { signal } = scope;
  const db = (action, params = {}) => api("db", {
    database, action, table: "", sql: "", limit: 0, offset: 0, columns: [], values: [], ...params,
  }, signal);
  let tables = [];
  let table;
  let structure;
  let offset = 0;
  let limit = 50;
  let view = "rows";
  let sql = "";
  let sequence = 0;
  const hiddenColumns = new Set();

  function listTables() {
    tablesPane.innerHTML = `<h2>Tables ${tables.length}</h2>` + tables.map((name, index) =>
      matches($("#table-search").value, name) ?
        `<button data-table="${index}" class="row${name === table && view !== "sql" ? " selected" : ""}">${icon("table")}<span class="truncate">${esc(name)}</span></button>` : ""
    ).join("");
    $("#sql").classList.toggle("selected", view === "sql");
  }

  async function loadTables() {
    const reload = $("#reload-tables");
    reload.disabled = true;
    try {
      const result = await db("tables");
      if (signal.aborted) return;
      tables = result.rows.map(row => row[0]);
      if (!tables.includes(table)) {
        table = tables[0];
        offset = 0;
        hiddenColumns.clear();
      }
      listTables();
      if (view !== "sql") loadData();
    } catch (error) {
      if (!signal.aborted) tablesPane.innerHTML = errorBox(error);
    } finally {
      reload.disabled = false;
    }
  }

  function consoleView() {
    ++sequence;
    view = "sql";
    listTables();
    workspace.innerHTML = `<form class="query">
      <div class="toolbar"><h2>SQL console</h2><span class="pill">Read only</span>
        <button class="btn push">${icon("play")}Run query</button></div>
      <textarea id="sql-statement" aria-label="SQL statement" rows="6" required spellcheck="false" placeholder="SELECT …">${esc(sql)}</textarea>
      <small>Requires local query access. Run with Ctrl or ⌘ + Enter.</small>
    </form><div class="data-grid" id="result" aria-live="polite"></div>`;
    const input = $("#sql-statement");
    const form = $(".query");
    const output = $("#result");
    const run = $("button", form);
    input.focus();
    input.addEventListener("input", () => { sql = input.value; });
    input.addEventListener("keydown", event => {
      if ((event.ctrlKey || event.metaKey) && event.key === "Enter" && !run.disabled) form.requestSubmit();
    });
    form.addEventListener("submit", async event => {
      event.preventDefault();
      run.disabled = true;
      output.innerHTML = empty("Running query…");
      try {
        const result = await db("query", { sql });
        output.innerHTML = dbGrid(result) + empty(`${count(result.rows.length, "row")} returned`);
      } catch (error) {
        output.innerHTML = errorBox(error);
      } finally {
        run.disabled = false;
      }
    });
  }

  function toolbar() {
    return `<div class="tools">
      ${segment("view", ["Rows", "Structure"], view === "rows" ? 0 : 1)}
      ${button("filter-rows", "filter", "Filter this page", "btn", "Filter")}
      ${button("choose", "columns", "Choose columns", "btn", "Columns")}
      ${button("insert", "plus", "Add row", "btn push", "Add row")}
      ${button("export", "download", "Download visible rows as CSV", "btn")}
      ${button("reload-data", "reload", "Refresh", "btn")}
      ${button("console", "terminal", "SQL console", "btn")}
    </div>
    <div id="row-search" hidden>${search("row-filter", "Filter this page")}</div>
    <div class="data-grid" id="grid"></div>
    <div id="pages"></div>`;
  }

  async function loadData() {
    const current = ++sequence;
    if (!table) {
      workspace.innerHTML = empty("No public tables.");
      return;
    }
    workspace.innerHTML = toolbar();
    const grid = $("#grid");
    grid.innerHTML = empty("Loading…");
    onSegment("view", index => {
      view = index === 0 ? "rows" : "structure";
      hiddenColumns.clear();
      loadData();
    });
    $("#reload-data").addEventListener("click", loadData);
    $("#console").addEventListener("click", consoleView);
    for (const item of $$("#filter-rows, #choose, #insert, #export")) item.disabled = true;
    try {
      const [schema, data] = await Promise.all([
        db("structure", { table }),
        view === "rows" ? db("rows", { table, limit, offset }) : null,
      ]);
      if (signal.aborted || current !== sequence) return;
      structure = schema.rows;
      if (data && offset && data.total <= offset) {
        offset = Math.max(0, Math.ceil(data.total / limit) - 1) * limit;
        return loadData();
      }
      const result = data || schema;
      const filter = $("#row-filter");
      let visible;
      const draw = () => {
        const indexes = result.columns.map((_, i) => i).filter(i => !hiddenColumns.has(i));
        const project = row => indexes.map(i => row[i]);
        visible = {
          columns: project(result.columns),
          rows: result.rows.map(project).filter(row => matches(filter.value, ...row)),
        };
        grid.innerHTML = dbGrid(visible, data ? structure : [], data ? offset : 0) +
          (visible.rows.length ? "" : empty("No rows to show."));
      };
      draw();
      for (const item of $$("#filter-rows, #choose, #insert, #export")) item.disabled = false;
      $("#filter-rows").addEventListener("click", () => {
        const bar = $("#row-search");
        bar.hidden = !bar.hidden;
        if (bar.hidden) { filter.value = ""; draw(); }
        else filter.focus();
      });
      filter.addEventListener("input", draw);
      $("#export").addEventListener("click", () => downloadCSV(table, visible));
      $("#choose").addEventListener("click", () => {
        modal("Columns", `<div class="modal-body">${result.columns.map((name, index) =>
          `<label class="option"><input type="checkbox" value="${index}" ${hiddenColumns.has(index) ? "" : "checked"}>${esc(name)}</label>`).join("")}</div>`);
        const boxes = $$("input", dialog);
        const update = () => {
          const last = boxes.filter(item => item.checked).length === 1;
          boxes.forEach((box, index) => {
            box.disabled = last && box.checked;
            if (box.checked) hiddenColumns.delete(index);
            else hiddenColumns.add(index);
          });
          draw();
        };
        boxes.forEach(box => box.addEventListener("change", update));
        update();
      });
      $("#insert").addEventListener("click", insert);
      if (data) pagination(data.total);
    } catch (error) {
      if (!signal.aborted && current === sequence) grid.innerHTML = errorBox(error);
    }
  }

  function pagination(total) {
    const pageCount = Math.max(1, Math.ceil(total / limit));
    const number = 1 + offset / limit;
    $("#pages").innerHTML = `<span>${total ? offset + 1 : 0}–${Math.min(total, offset + limit)} of ${esc(total)}</span>
      <label class="row push">Rows per page<select id="limit">${[10, 25, 50, 100].map(n => option(n, n, limit)).join("")}</select></label>
      <label class="row">Page<input id="page" type="number" min="1" max="${pageCount}" value="${number}">of ${pageCount}</label>
      ${button("prev-page", "left", "Previous page", "btn")}${button("next-page", "right", "Next page", "btn")}`;
    $("#prev-page").disabled = number === 1;
    $("#next-page").disabled = number === pageCount;
    $("#prev-page").addEventListener("click", () => { offset -= limit; loadData(); });
    $("#next-page").addEventListener("click", () => { offset += limit; loadData(); });
    $("#limit").addEventListener("change", event => { limit = Number(event.target.value); offset = 0; loadData(); });
    $("#page").addEventListener("change", event => {
      const requested = Number(event.target.value);
      if (Number.isInteger(requested) && requested >= 1 && requested <= pageCount) {
        offset = limit * (requested - 1);
        loadData();
      } else event.target.value = number;
    });
  }

  function insert() {
    modal(`Add row · ${table}`, `<form id="add-row" class="modal-body">
      <small>Requires local insert access. Fields set to Default are omitted.</small>
      ${structure.map(([name, type, nullable], i) =>
        `<div class="field">
          <label for="field-${i}">${esc(name)}<small>${esc(type)}</small></label>
          <select aria-label="${esc(name)} mode"><option>Default</option><option>Value</option>
            ${/^(yes|true|t|1)$/i.test(nullable) ? "<option>NULL</option>" : ""}</select>
          <input id="field-${i}" type="text" disabled>
        </div>`).join("")}
      <div id="insert-error"></div>
      <button class="btn primary">${icon("plus")}Insert row</button>
    </form>`);
    const form = $("#add-row");
    const fields = $$(".field", form);
    fields.forEach(field => {
      $("select", field).addEventListener("change", event => {
        const input = $("input", field);
        input.disabled = event.target.value !== "Value";
        if (!input.disabled) input.focus();
      });
    });
    form.addEventListener("submit", async event => {
      event.preventDefault();
      const columns = [];
      const values = [];
      fields.forEach((field, index) => {
        const mode = $("select", field).value;
        if (mode === "Default") return;
        columns.push(structure[index][0]);
        values.push(mode === "NULL" ? null : $("input", field).value);
      });
      const submit = $("button", form);
      submit.disabled = true;
      try {
        await db("insert", { table, columns, values });
        if (signal.aborted) return;
        if (form.isConnected) dialog.close();
        notify("Row inserted");
        if (view !== "sql") loadData();
      } catch (error) {
        $("#insert-error", form).innerHTML = errorBox(error);
      } finally {
        submit.disabled = false;
      }
    });
  }

  $("#table-search").addEventListener("input", listTables);
  $("#reload-tables").addEventListener("click", loadTables);
  $("#sql").addEventListener("click", consoleView);
  tablesPane.addEventListener("click", event => {
    const row = event.target.closest("[data-table]");
    if (!row) return;
    table = tables[row.dataset.table];
    view = "rows";
    hiddenColumns.clear();
    offset = 0;
    listTables();
    loadData();
  });
  loadTables();
}

function dbGrid({ columns, rows }, structure = [], offset = 0) {
  const fields = columns.map(column => structure.find(row => row[0] === column) || []);
  return `<table><thead><tr><th aria-label="Row number"></th>${columns.map((name, i) => {
    const [, type, , , key] = fields[i];
    const primary = key && !/^(no|false|f|0)$/i.test(key);
    return `<th>${primary ? icon("key") : ""}${esc(name)}${type ? `<small>${esc(type)}</small>` : ""}</th>`;
  }).join("")}</tr></thead>
  <tbody>${rows.map((row, i) => `<tr><td>${offset + i + 1}</td>${row.map((value, index) =>
    `<td class="${/int|real|float|double|numeric|decimal/i.test(fields[index][1]) ? "number" : ""}" title="${esc(value)}">${value === null ? "<em>NULL</em>" : esc(value)}</td>`
  ).join("")}</tr>`).join("")}</tbody></table>`;
}

function downloadCSV(table, data) {
  const quote = value => `"${String(value ?? "").replace(/^[=+@\-\t\r]/, "'$&").replaceAll('"', '""')}"`;
  const csv = [data.columns, ...data.rows].map(row => row.map(quote).join(",")).join("\r\n");
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" }));
  link.download = `${table}.csv`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}

window.addEventListener("hashchange", render);
load();
