const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const source = fs.readFileSync('assets/js/ruffle_inject.js', 'utf8');
function page(host = 's48-kabam-sq.7road.net') {
  const events = new Map();
  class Document {
    get domain() { return host; }
    set domain(value) { if (value !== host) { const e = new Error('origin'); e.name = 'SecurityError'; throw e; } }
    addEventListener(name, callback) { events.set(name, callback); }
  }
  class NativeCustomEvent { constructor(type, options) { this.type = type; this.detail = options?.detail; } }
  class XHR { open() {} send() {} }
  const ctx = { Document, document: new Document(), CustomEvent: NativeCustomEvent,
    location: {hostname: host, pathname: '/client/game.jsp', origin: `https://${host}`},
    XMLHttpRequest: XHR, console: {info(){}, warn(){}}, addEventListener(){} };
  ctx.window = ctx;
  vm.createContext(ctx);
  vm.runInContext(source, ctx);
  return {ctx, events, NativeCustomEvent};
}
test('game domain workaround keeps the real origin', () => {
  const {ctx} = page();
  ctx.document.domain = 'r2games.com';
  assert.equal(ctx.document.domain, 's48-kabam-sq.7road.net');
  assert.throws(() => {ctx.document.domain = 'unrelated.example';}, {name: 'SecurityError'});
});
test('game analytics and DOM CustomEvent can coexist', () => {
  const {ctx, events, NativeCustomEvent} = page();
  ctx.CustomEvent = () => { const e = new Error('cross origin'); e.name = 'SecurityError'; throw e; };
  events.get('DOMContentLoaded')();
  assert.doesNotThrow(() => ctx.CustomEvent(['loading', 1]));
  const event = new ctx.CustomEvent('loadedmetadata', {detail: 42});
  assert.ok(event instanceof NativeCustomEvent);
  assert.equal(event.type, 'loadedmetadata');
  assert.equal(event.detail, 42);
});
test('unrelated pages retain their native event constructor', () => {
  const {ctx, NativeCustomEvent} = page('unrelated.example');
  assert.equal(ctx.CustomEvent, NativeCustomEvent);
  assert.throws(() => {ctx.document.domain = 'r2games.com';}, {name: 'SecurityError'});
});
