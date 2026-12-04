/// It keeps what must be JavaScript in JavaScript: handles with methods and pose properties, plain arithmetic helpers,
/// and functions a program passes in. Everything that makes a mark crosses to Swift through `ask`.
enum ProgramPrelude {
    static let source = #"""
    (function (global, native, W, H, vocabulary, toneNames, ink, canvasUnitPoints) {
      'use strict';
      var parse = JSON.parse, quote = JSON.stringify;

      function encode(v, depth) {
        if (v === null || v === undefined) return 'null';
        switch (typeof v) {
          case 'number': return v === v ? (v === Infinity ? 'Infinity' : v === -Infinity ? '-Infinity' : String(v)) : 'NaN';
          case 'string': return quote(v);
          case 'boolean': return v ? 'true' : 'false';
          case 'object': break;
          default: return 'null';
        }
        if (depth > 24) return 'null';
        if (typeof v.toJSON === 'function') return encode(v.toJSON(), depth + 1);
        var parts = [];
        if (Array.isArray(v)) {
          for (var i = 0; i < v.length; i++) parts.push(encode(v[i], depth + 1));
          return '[' + parts.join(',') + ']';
        }
        var keys = Object.keys(v);
        for (var k = 0; k < keys.length; k++) {
          var item = v[keys[k]];
          if (item === undefined || typeof item === 'function' || typeof item === 'symbol') continue;
          parts.push(quote(keys[k]) + ':' + encode(item, depth + 1));
        }
        return '{' + parts.join(',') + '}';
      }

      function ask(name, args, fn) {
        var n = args.length;
        while (n > 0 && args[n - 1] === undefined) n--;
        var parts = [];
        for (var i = 0; i < n; i++) parts.push(encode(args[i], 0));
        var answer = native(name, '[' + parts.join(',') + ']', fn);
        if (answer.charCodeAt(0) === 33) throw new Error(answer.slice(1));
        return parse(answer.slice(1));
      }

      var api = { W: W, H: H, PI: Math.PI };

      // in scope for every program there, as the cursor colour and points to canvas units.
      api.INK = ink;
      api.__pt = function (v) { return v / canvasUnitPoints; };

      // Math by its bare name, and a seeded random: the same program always draws the same picture.
      ['sin', 'cos', 'abs', 'min', 'max', 'sqrt', 'round', 'floor', 'ceil', 'trunc', 'sign', 'pow', 'exp', 'log', 'log2', 'log10',
       'hypot', 'atan2', 'atan', 'asin', 'acos', 'tan', 'sinh', 'cosh', 'tanh', 'cbrt'].forEach(function (n) { api[n] = Math[n]; });
      function random() { return ask('random', []); }
      Math.random = random;
      api.random = random;

      // Plain arithmetic on [x, y]. Stays in JavaScript so a tick function can use it inside its 8 ms.
      api.range = function (n) { var out = []; for (var i = 0; i < n; i++) out.push(i); return out; };
      api.lerp = function (a, b, t) { return a + (b - a) * t; };
      api.polar = function (cx, cy, r, a) { return [cx + Math.cos(a) * r, cy + Math.sin(a) * r]; };
      api.add = function (a, b) { return [a[0] + b[0], a[1] + b[1]]; };
      api.sub = function (a, b) { return [a[0] - b[0], a[1] - b[1]]; };
      api.mul = function (a, k) { return [a[0] * k, a[1] * k]; };
      api.mid = function (a, b) { return [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]; };
      api.along = function (a, b, t) { return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; };
      api.dist = function (a, b) { return Math.hypot(b[0] - a[0], b[1] - a[1]); };
      api.angle = function (a, b) { return Math.atan2(b[1] - a[1], b[0] - a[0]); };
      api.perp = function (a, b) {
        var dx = b[0] - a[0], dy = b[1] - a[1], d = Math.hypot(dx, dy) || 1;
        return [-dy / d, dx / d];
      };
      api.rotate = function (p, c, a) {
        var dx = p[0] - c[0], dy = p[1] - c[1], cs = Math.cos(a), sn = Math.sin(a);
        return [c[0] + dx * cs - dy * sn, c[1] + dx * sn + dy * cs];
      };

      vocabulary.forEach(function (name) {
        api[name] = function () { return ask(name, Array.prototype.slice.call(arguments)); };
      });
      api.say = function (s) { ask('say', [String(s)]); };

      // No mark, no line: the host reads these.
      ['plan', 'seen', 'noted', 'lessonTitle', 'task', 'waitForUser', 'onScreen'].forEach(function (name) {
        api[name] = function (value) { ask('dir:' + name, [value]); };
      });

      // ---- graph and timeline.
      function warn(text) { ask('warn', [text]); }

      function lineHandle(g, s) {
        s.y = function (u) { return ask('g:sy', [s.sid, u]); };
        s.at = function (u) { return ask('g:sat', [s.sid, u]); };
        return s;
      }

      api.graph = function (x, y, w, h, o) {
        var made = ask('g:new', [x, y, w, h, o]), id = made.gid;
        var g = {
          box: made.box, origin: made.origin,
          x: function (v) { return ask('g:x', [id, v]); },
          y: function (v) { return ask('g:y', [id, v]); },
          at: function (u, v) { return ask('g:at', [id, u, v]); },
          plot: function (what, po) {
            if (typeof what === 'function') return lineHandle(g, ask('g:plotFn', [id, po], what));
            if (Array.isArray(what)) return lineHandle(g, ask('g:plot', [id, what, po]));
            warn('graph: plot() takes a function or a list of [x, y] points');
            return null;
          },
          line: function (a, b, po) { return lineHandle(g, ask('g:line', [id, a, b, po])); },
          shift: function (s, dx, dy, po) {
            if (!s || s.sid === undefined) { warn('graph: shift() works only on a line from plot() or line()'); return null; }
            return lineHandle(g, ask('g:shift', [id, s.sid, +dx || 0, +dy || 0, po]));
          },
          cross: function (a, b) {
            if (!a || !b || a.sid === undefined || b.sid === undefined) { warn('graph: cross() takes two lines'); return null; }
            return ask('g:cross', [id, a.sid, b.sid]);
          },
          point: function (a, b, po) {
            if (Array.isArray(a)) { po = b; b = a[1]; a = a[0]; }
            var p = ask('g:point', [id, a == null ? NaN : a, b == null ? NaN : b, po]);
            if (p) p.data = [a, b];
            return p;
          }
        };
        return g;
      };

      api.timeline = function (x, y, w, events, o) {
        var made = ask('t:new', [x, y, w, events, o]), id = made.tid;
        return {
          marks: made.events, events: made.events, start: made.start, end: made.end,
          at: function (d) { return ask('t:at', [id, d]); },
          slot: function (i) { return ask('t:slot', [id, i]); }
        };
      };

      // ---- figure():, data for the 3D stage. Geometry and placement come from the kernel in Swift.
      var ticks = {};

      function Part(made) {
        Object.defineProperty(this, '__h', { value: made.h });
        this.id = made.id;
        this.kind = 'part';
        if (made.name != null) this.name = made.name;
      }
      ['spin', 'bob', 'orbit', 'pulse'].forEach(function (m) {
        Part.prototype[m] = function (op) { ask('p:motion', [this.__h, m, op || {}]); return this; };
      });
      Part.prototype.path = function (points, op) { ask('p:motion', [this.__h, 'path', points === undefined ? null : points, op || {}]); return this; };
      ['pos', 'rot', 'scale', 'show', 'glow', 'color'].forEach(function (field) {
        Object.defineProperty(Part.prototype, field, {
          get: function () { return ask('p:get', [this.__h, field]); },
          set: function (value) { ask('p:set', [this.__h, field, value === undefined ? null : value]); }
        });
      });

      function part(made) { return made ? new Part(made) : null; }

      api.__name3d = function (name) { ask('f:name', [name]); };

      api.figure = function (x, y, w, h, o) {
        var made = ask('f:new', [x, y, w, h, o]);
        if (!made) return null;
        var id = made.id;
        var f = { id: id, kind: 'figure', box: made.box, ink: made.ink };
        ['box', 'cyl', 'cylinder', 'cone', 'tube', 'lathe', 'sphere', 'torus', 'capsule', 'pipe', 'spring', 'gear', 'extrude', 'blob', 'poly'].forEach(function (kind) {
          f[kind] = function (op) { return part(ask('f:shape', [id, kind, op || {}])); };
        });
        f.arrow = function (a, op) {
          if (Array.isArray(a)) return part(ask('f:arrow', [id, a, op || {}]));
          return part(ask('f:shape', [id, 'arrow', a || {}]));
        };
        f.surface = function (fn, op) {
          return part(ask('f:surface', [id, op || {}], typeof fn === 'function' ? fn : undefined));
        };
        f.group = function (a, b) {
          if (typeof a === 'function') return part(ask('f:group', [id, b || {}], function () { a(f); }));
          return part(ask('f:group', [id, a || {}]));
        };
        f.build = function (fn, op) {
          if (typeof fn !== 'function') return f;
          ask('f:build', [id, op && op.parent && op.parent.id ? op.parent.id : null], function () { fn(f); });
          return f;
        };
        f.part = function (which) { return part(ask('f:part', [id, which === undefined ? null : which])); };
        f.label = function (point, text, op) {
          var place = point && point.id ? { part: point.id } : { point: point === undefined ? null : point };
          return ask('f:label', [id, place, text === undefined ? null : text, op || {}]);
        };
        f.tick = function (fn) {
          if (typeof fn !== 'function') { ask('f:tick', [id, false]); return null; }
          var made = ask('f:tick', [id, true]);
          ticks[made.id] = fn;
          return made;
        };
        f.readout = function (values) { ask('f:readout', [id, values || {}]); return f; };
        f.move = function (target, op) {
          var known = target && target.__h !== undefined ? target : target && target.id ? f.part(target.id) : null;
          var moved = ask('f:move', [known ? known.__h : -1, op || {}]);
          return moved ? known : null;
        };
        f.view = function (op) { ask('f:view', [id, op || {}]); return f; };
        f.camera = f.view;
        return f;
      };

      // ---- scene3d(): the older stage. are data only; no kernel recipe.
      function finite(v) { return typeof v === 'number' && isFinite(v); }
      function v3(v, fallback) { return Array.isArray(v) && v.length >= 3 && finite(v[0]) && finite(v[1]) && finite(v[2]) ? [v[0], v[1], v[2]] : fallback; }
      function axis3(v, fallback) {
        if (typeof v === 'string') {
          var m = /^\s*([+-]?)\s*([xyz])\s*$/i.exec(v);
          if (m) { var a = [0, 0, 0]; a['xyz'.indexOf(m[2].toLowerCase())] = m[1] === '-' ? -1 : 1; return a; }
        }
        return v3(v, fallback);
      }
      function merged() {
        var out = {};
        for (var i = 0; i < arguments.length; i++) { var s = arguments[i]; if (s) Object.keys(s).forEach(function (k) { out[k] = s[k]; }); }
        return out;
      }
      var sceneMaterialKeys = ['color', 'roughness', 'metalness', 'emissive', 'emissiveIntensity', 'opacity', 'double', 'flat', 'bands', 'colors', 'glow'];

      api.scene3d = function (x, y, w, h, build, o) {
        o = o || {};
        if (![x, y, w, h].every(finite) || w < 24 || h < 24) { warn('scene3d() requires x, y, width and height in pixels'); return null; }
        var made = ask('s3:new', [x, y, w, h, o]), sid = made.id, ink = made.ink, parts = 0, labels = 0, parent = null;
        function tone(c) { return typeof c === 'string' ? ask('s3:tone', [c]) : c; }
        function push(m) { return ask('s3:mark', [m]); }
        function motion(target, kind, fields) { push({ do: 'motion3d', stage: sid, op: merged({ target: target.id, kind: kind }, fields) }); }
        function handle(id) {
          return {
            id: id, kind: 'part',
            spin: function (op) { op = op || {}; motion(this, 'spin', { axis: axis3(op.axis, [0, 1, 0]), period: finite(op.period) ? op.period : 6 }); return this; },
            bob: function (op) { op = op || {}; motion(this, 'bob', { axis: axis3(op.axis, [0, 1, 0]), amount: finite(op.amount) ? op.amount : 0.1, period: finite(op.period) ? op.period : 3 }); return this; },
            orbit: function (op) { op = op || {}; motion(this, 'orbit', { axis: axis3(op.axis, [0, 1, 0]), center: v3(op.center, [0, 0, 0]), period: finite(op.period) ? op.period : 8 }); return this; },
            path: function (points, op) {
              op = op || {};
              var pts = (points || []).map(function (p) { return v3(p, null); }).filter(Boolean), once = op.once === true;
              if (pts.length >= 2) motion(this, 'path', merged({ points: pts, closed: !once && op.closed !== false, period: finite(op.period) ? op.period : 6 }, once ? { once: true } : null));
              return this;
            },
            pulse: function (op) { op = op || {}; motion(this, 'pulse', { amount: finite(op.amount) ? Math.max(-0.5, Math.min(0.5, op.amount)) : 0.08, period: finite(op.period) ? op.period : 1 }); return this; }
          };
        }
        function place(kind, params) {
          var p = merged(params), material = {};
          sceneMaterialKeys.forEach(function (k) { if (p[k] !== undefined) material[k] = p[k]; });
          ['color', 'emissive'].forEach(function (k) { if (material[k] != null) material[k] = tone(material[k]); });
          ['bands', 'colors'].forEach(function (k) { if (Array.isArray(material[k])) material[k] = material[k].map(tone); });
          var id = sid + 'p' + (++parts);
          var m = { do: 'part3d', id: id, stage: sid, kind: kind, pos: v3(p.at, [0, 0, 0]), rotate3: v3(p.rotate, [0, 0, 0]),
                    scale3: finite(p.scale) ? p.scale : 1, material: material, parent: (p.parent && p.parent.id) || parent };
          ['at', 'rotate', 'scale', 'parent'].concat(sceneMaterialKeys).forEach(function (k) { delete p[k]; });
          m.params = p;
          push(m);
          return handle(id);
        }
        var s = {
          id: sid, kind: 'stage', box: [x, y, w, h],
          sphere: function (op) { return place('sphere', merged({ r: 1 }, op)); },
          box: function (op) { return place('box', merged({ size: [1, 1, 1], radius: 0 }, op)); },
          cylinder: function (op) { return place('cylinder', merged({ r: 0.5, h: 1 }, op)); },
          cone: function (op) { return place('cone', merged({ r: 0.5, h: 1 }, op)); },
          torus: function (op) { return place('torus', merged({ r: 1, tube: 0.25 }, op)); },
          ring: function (op) { return place('ring', merged({ inner: 1, outer: 1.5 }, op)); },
          capsule: function (op) { return place('capsule', merged({ r: 0.3, h: 1 }, op)); },
          tube: function (points, op) { return place('tube', merged({ r: 0.08, closed: false }, op, { points: (points || []).map(function (p) { return v3(p, null); }).filter(Boolean) })); },
          lathe: function (profile, op) { return place('lathe', merged(op, { profile: (profile || []).filter(function (p) { return Array.isArray(p) && finite(p[0]) && finite(p[1]); }) })); },
          extrude: function (d, op) { return place('extrude', merged({ depth: 0.3, unit: 0.01 }, op, { d: String(d || '') })); },
          surface: function (fn, op) {
            op = op || {};
            var segments = Math.max(4, Math.min(160, op.segments || 80)), rows = Math.max(2, Math.min(80, op.rows || 16)), u = op.u || [0, 1], v = op.v || [0, 1], grid = [];
            function r3(n) { return Math.round(n * 1000) / 1000; }
            try {
              for (var j = 0; j <= rows; j++) {
                var row = [];
                for (var i = 0; i <= segments; i++) row.push(v3(fn(u[0] + (u[1] - u[0]) * i / segments, v[0] + (v[1] - v[0]) * j / rows), [0, 0, 0]).map(r3));
                grid.push(row);
              }
            } catch (e) { warn('surface() function failed: ' + e.message); return null; }
            var rest = merged(op);
            delete rest.segments; delete rest.rows; delete rest.u; delete rest.v;
            rest.grid = grid;
            return place('surface', rest);
          },
          group: function (fn, op) {
            var g = place('group', merged(op));
            if (typeof fn === 'function') { var saved = parent; parent = g.id; try { fn(s); } finally { parent = saved; } }
            return g;
          },
          camera: function (op) {
            op = op || {};
            var c = {};
            if (finite(op.tilt)) c.tilt = Math.max(-80, Math.min(80, op.tilt));
            if (finite(op.fov)) c.fov = op.fov;
            if (finite(op.spin)) c.spin = op.spin;
            var target = v3(op.target, null); if (target) c.target = target;
            if (finite(op.turn)) c.turn = Math.max(-180, Math.min(180, op.turn));
            push({ do: 'camera3d', stage: sid, op: c });
            return s;
          },
          label: function (point, text, op) {
            op = op || {};
            var t = String(text == null ? '' : text).trim();
            if (!t) return null;
            var follows = point && point.id;
            return push({ do: 'label3d', id: sid + 'l' + (++labels), stage: sid, point: follows ? null : v3(point, [0, 0, 0]), follow: follows ? point.id : null,
                          text: t.slice(0, 60), side: op.side === 'left' || op.side === 'right' ? op.side : null,
                          size: finite(op.size) ? Math.max(15, Math.min(28, op.size)) : 19, tone: op.tone || ink });
          },
          build: function (fn, op) {
            if (typeof fn !== 'function') return s;
            var saved = parent;
            if (op && op.parent && op.parent.id) parent = op.parent.id;
            try { fn(s); } finally { parent = saved; }
            return s;
          },
          part: function (which) {
            var n = /^(?:st\d+)?p?(\d+)$/.exec(String(which == null ? '' : which).trim());
            return n ? handle(sid + 'p' + n[1]) : null;
          }
        };
        if (typeof build === 'function') build(s);
        return s;
      };

      toneNames.forEach(function (t) { if (!(t in api)) api[t] = t; });  // forgiving: tone: leaf works like tone: 'leaf'

      Object.keys(api).forEach(function (name) { global[name] = api[name]; });

      return {
        names: Object.keys(api),
        runTick: function (id, t, dt) {
          var fn = ticks[id];
          if (typeof fn === 'function') fn(t, dt);
        }
      };
    })
    """#
}
