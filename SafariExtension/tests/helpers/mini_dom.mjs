// Tiny test-only DOM for engine tests: parses a well-formed HTML fixture and supports the
// handful of DOM calls engine.js makes (querySelectorAll, closest, textContent, style,
// attributes). Selectors: tag, #id, .class, [attr] / [attr='v'] compounds joined by
// descendant spaces, comma lists. No dependencies, so the suite runs with plain `node --test`.

class MiniStyle {
  constructor() { this.props = new Map(); }
  setProperty(k, v) { this.props.set(k, v); }
  removeProperty(k) { this.props.delete(k); }
  get display() { return this.props.get("display") || ""; }
}

export class MiniNode {
  constructor(tag, attrs, parent) {
    this.tagName = tag;
    this.attrs = new Map(attrs);
    this.parentNode = parent;
    this.children = [];
    this.text = null;
    this.style = new MiniStyle();
  }
  get textContent() {
    if (this.text !== null) return this.text;
    return this.children.map((c) => c.textContent).join("");
  }
  getAttribute(k) { return this.attrs.has(k) ? this.attrs.get(k) : null; }
  setAttribute(k, v) { this.attrs.set(k, String(v)); }
  removeAttribute(k) { this.attrs.delete(k); }
  get isElement() { return this.text === null; }
  *descendants() {
    for (const c of this.children) {
      if (!c.isElement) continue;
      yield c;
      yield* c.descendants();
    }
  }
  querySelectorAll(selector) {
    const parts = parseSelectorList(selector);
    return [...this.descendants()].filter((el) => parts.some((chain) => matchesChain(el, chain)));
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
  matches(selector) { return parseSelectorList(selector).some((chain) => matchesChain(this, chain)); }
  closest(selector) {
    for (let n = this; n && n.isElement && n.tagName !== "#document"; n = n.parentNode) {
      if (n.matches(selector)) return n;
    }
    return null;
  }
  remove() {
    if (!this.parentNode) return;
    this.parentNode.children = this.parentNode.children.filter((c) => c !== this);
    this.parentNode = null;
  }
  appendChild(child) {
    child.parentNode = this;
    this.children.push(child);
    return child;
  }
}

function parseCompound(src) {
  const re = /([a-zA-Z][\w-]*)|#([\w-]+)|\.([\w-]+)|\[([\w-]+)(?:=['"]([^'"]*)['"])?\]/g;
  const out = { tag: null, id: null, classes: [], attrs: [] };
  let m;
  let consumed = 0;
  while ((m = re.exec(src))) {
    if (m.index !== consumed) throw new Error(`mini_dom: unsupported selector "${src}"`);
    consumed = re.lastIndex;
    if (m[1]) out.tag = m[1].toLowerCase();
    else if (m[2]) out.id = m[2];
    else if (m[3]) out.classes.push(m[3]);
    else out.attrs.push([m[4], m[5]]);
  }
  if (consumed !== src.length) throw new Error(`mini_dom: unsupported selector "${src}"`);
  return out;
}

function parseSelectorList(selector) {
  return selector.split(",").map((s) => s.trim().split(/\s+/).map(parseCompound));
}

function matchesCompound(el, c) {
  if (!el || !el.isElement || el.tagName === "#document") return false;
  if (c.tag && el.tagName !== c.tag) return false;
  if (c.id && el.getAttribute("id") !== c.id) return false;
  const cls = (el.getAttribute("class") || "").split(/\s+/);
  if (c.classes.some((k) => !cls.includes(k))) return false;
  for (const [k, v] of c.attrs) {
    if (!el.attrs.has(k)) return false;
    if (v !== undefined && el.getAttribute(k) !== v) return false;
  }
  return true;
}

function matchesChain(el, chain) {
  if (!matchesCompound(el, chain[chain.length - 1])) return false;
  let i = chain.length - 2;
  for (let n = el.parentNode; n && i >= 0; n = n.parentNode) {
    if (matchesCompound(n, chain[i])) i -= 1;
  }
  return i < 0;
}

export function parseHtml(html) {
  const doc = new MiniNode("#document", [], null);
  doc.location = { pathname: "/results" };
  let cur = doc;
  const src = html.replace(/<!--[\s\S]*?-->/g, "");
  const tokenRe = /<\/([\w-]+)\s*>|<([\w-]+)((?:\s+[\w:-]+(?:="[^"]*")?)*)\s*(\/?)>|([^<]+)/g;
  let m;
  while ((m = tokenRe.exec(src))) {
    if (m[1]) {
      if (cur.tagName !== m[1].toLowerCase()) throw new Error(`mini_dom: </${m[1]}> closes <${cur.tagName}>`);
      cur = cur.parentNode;
    } else if (m[2]) {
      const attrs = [...m[3].matchAll(/([\w:-]+)(?:="([^"]*)")?/g)].map((a) => [a[1], a[2] ?? ""]);
      const el = new MiniNode(m[2].toLowerCase(), attrs, cur);
      cur.children.push(el);
      if (!m[4]) cur = el;
    } else if (m[5]) {
      const t = new MiniNode("#text", [], cur);
      t.text = m[5];
      cur.children.push(t);
    }
  }
  if (cur !== doc) throw new Error(`mini_dom: <${cur.tagName}> never closed`);
  return doc;
}
