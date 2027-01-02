// Copyright (C) 2026-2027 Nobuto Kaitoh
// SPDX-License-Identifier: GPL-3.0-or-later
// This file is part of yamada. See LICENSE for the license text.

// Guarantee: incremental overlay updates keep live controls and reject older publications.
// Failure mode: a redraw destroys an active control, or an older payload replaces newer data.
// Preserve live controls and event revisions while rejecting older publications.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
class Element {
  constructor() { this.children = []; this.style = {}; this.dataset = {}; this.attributes = {}; this.listeners = {}; }
  set innerHTML(value) { assert.equal(value, ''); this.children.forEach(child => { child.parent = null; }); this.children = []; }
  setAttribute(key, value) { this.attributes[key] = value; }
  get classList() { return {contains: name => String(this.attributes.class || '').split(' ').includes(name),
    toggle: (name, enabled) => { const values = new Set(String(this.attributes.class || '').split(' ').filter(Boolean));
      enabled ? values.add(name) : values.delete(name); this.attributes.class = [...values].join(' '); }}; }
  addEventListener(name, callback) { this.listeners[name] = callback; }
  appendChild(child) { child.remove(); this.children.push(child); child.parent = this; return child; }
  insertBefore(child, reference) { child.remove(); const index = this.children.indexOf(reference);
    this.children.splice(index < 0 ? this.children.length : index, 0, child); child.parent = this; }
  remove() { if (this.parent) { this.parent.children.splice(this.parent.children.indexOf(this), 1); this.parent = null; } }
  replaceWith(child) { const parent = this.parent; const index = parent.children.indexOf(this);
    this.remove(); parent.children.splice(index, 0, child); child.parent = parent; }
}
const layers = Object.fromEntries(['overlay', 'tab-controls', 'grid-controls'].map(id => [id, new Element()]));
const context = {document: {getElementById: id => layers[id], createElement: () => new Element(),
  createElementNS: () => new Element(), addEventListener() {} }};
vm.createContext(context);
const html = fs.readFileSync(path.join(__dirname, '../resources/EditorInteractionOverlay.html'), 'utf8');
vm.runInContext(html.match(/<script>([\s\S]*?)<\/script>/)[1], context);
const data = {width: 300, height: 200, rootId: 'root', surfaceBounds: [-14, -14, 328, 228],
  components: [{id: 'a', x: 10, y: 10, width: 50, height: 20, selected: false},
    {id: 'b', x: 70, y: 10, width: 50, height: 20, selected: false}],
  gridEditor: {revision: 1, activeGridId: 'grid', outerBounds: [0, 0, 300, 200],
    innerBounds: [0, 0, 300, 200], editable: true, geometryAvailable: true,
    rowTracks: [{index: 1, bounds: [0, 0, 300, 200], editable: true}], columnTracks: [],
    children: [{id: 'a', bounds: [10, 10, 50, 20], selected: false, editable: true}]}};
const listeners = {};
const component = {Data: structuredClone(data), addEventListener(name, callback) { listeners[name] = callback; }};
context.setup(component);
component.Data = structuredClone(data);
component.Data.gridEditor.revision = 0;
listeners.DataChanged({});
assert.equal(context.currentData.gridEditor.revision, 1, 'initial setup also establishes the accepted revision');
const outline = context.outlineNodes.get('a').node;
const header = context.gridTrackHost.children.find(node => node.className === 'track-settings');
let opened;
context.openTrackPopover = (_, grid) => { opened = grid.revision; };
component.Data = structuredClone(data);
component.Data.gridEditor.revision = 2;
component.Data.components[0].selected = true;
component.Data.gridEditor.children[0].selected = true;
listeners.DataChanged({});
assert.equal(context.outlineNodes.get('a').node, outline);
assert.equal(outline.classList.contains('selected'), true);
assert.equal(context.gridTrackHost.children.find(node => node.className === 'track-settings'), header);
header.listeners.click({stopPropagation() {}});
assert.equal(opened, 2, 'retained event closures use the latest accepted revision');
component.Data = structuredClone(data); // An obsolete native publication must not replace newer selection.
listeners.DataChanged({});
assert.equal(context.currentData.gridEditor.revision, 2);
assert.equal(outline.classList.contains('selected'), true);
component.Data = structuredClone(context.currentData);
component.Data.gridEditor.revision = 3;
component.Data.components[0].width = 60;
component.Data.components.pop();
listeners.DataChanged({});
assert.notEqual(context.outlineNodes.get('a').node, outline);
assert.equal(context.outlineNodes.has('b'), false);
assert.equal(outline.parent, null);
console.log('Diff rendering preserves controls, updates bindings, removes nodes, and rejects stale publications.');

// Geometry-preserving property commits advance safety and event revisions without redrawing regions.
context.currentData.geometryRevision = 3;
component.Data = structuredClone(context.currentData);
component.Data.gridEditor.revision = 4;
component.Data.reparentRevision = 10;
component.Data.reparentTargets = [{id: 'parent', name: 'RenamedContainer'}];
let renders = 0;
const render = context.render;
context.render = () => { renders += 1; };
listeners.DataChanged({});
assert.equal(renders, 0, 'same geometry must not rebuild selection or pointer regions');
assert.equal(context.currentData.reparentRevision, 10);
assert.equal(context.currentData.reparentTargets[0].name, 'RenamedContainer',
  'member renames update target labels without rebuilding pointer regions');
header.listeners.click({stopPropagation() {}});
assert.equal(opened, 4, 'retained track controls still use the newest command revision');
component.Data = structuredClone(component.Data);
component.Data.gridEditor.revision = 5;
component.Data.geometryRevision = 5;
listeners.DataChanged({});
assert.equal(renders, 1, 'native layout or catalog invalidation must restore rendering');
context.render = render;
console.log('Geometry reuse skips region rendering while preserving current event revisions.');

// Guarantee: a tab group offers one option for each tab, including a single tab, whose title MATLAB sends as a string.
// Failure mode: the string is iterated as an array, and the exception stops the rest of the overlay from rendering.
for (const [titles, expected] of [[['One', 'Two'], ['One', 'Two']], [['One'], ['One']], ['One', ['One']], ['', ['']], [[], null]]) {
  context.renderTabControls([{id: 'group', tabGroup: true, tabTitles: titles, tabSelected: 1, x: 0, y: 0, width: 100, height: 100}]);
  const selector = layers['tab-controls'].children[0];
  assert.deepEqual(selector ? selector.children.map(option => option.textContent) : null, expected);
}
