// The shop's ordering page (/s/<token>; FEATURE_PLAN.md Phase 8). Talks to
// /api/portal (src/routes/portal.js). A file, not inline: the CSP is
// script-src 'self'. Every value from the server goes in with textContent.
(function () {
  'use strict';
  var token = location.pathname.split('/').pop();
  var KEY = 'rp-portal-' + token;
  var session = null;
  var catalogue = [];
  var cart = {}; // sub_item_id -> { quantity, loose_qty, price, qty_per_box }
  var gst = false;

  function $(id) { return document.getElementById(id); }
  function el(tag, attrs, kids) {
    var n = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'text') n.textContent = attrs[k];
      else if (k === 'cls') n.className = attrs[k];
      else n.setAttribute(k, attrs[k]);
    });
    (kids || []).forEach(function (c) { if (c) n.appendChild(c); });
    return n;
  }
  function rs(v) { return 'Rs.' + Number(v || 0).toFixed(2); }
  function dmy(s) { var d = String(s || '').slice(0, 10).split('-'); return d.length === 3 ? d[2] + '-' + d[1] + '-' + d[0] : ''; }
  function unitName(u) { return u.available_unit == null ? '' : Number(u.available_unit) + ' ' + (u.measuring_unit || ''); }
  function qtyName(l) {
    if (!l.qty_per_box) return String(l.quantity);
    if (!l.loose_qty) return l.quantity + ' box';
    if (!l.quantity) return l.loose_qty + ' pcs';
    return l.quantity + ' box + ' + l.loose_qty + ' pcs';
  }
  function store(v) { try { if (v) sessionStorage.setItem(KEY, v); else sessionStorage.removeItem(KEY); } catch (e) { /* private mode */ } }
  function stored() { try { return sessionStorage.getItem(KEY); } catch (e) { return null; } }

  function api(method, path, body) {
    var h = { 'Content-Type': 'application/json' };
    if (session) h.Authorization = 'Bearer ' + session;
    return fetch('/api/portal' + path, { method: method, headers: h, body: body ? JSON.stringify(body) : undefined })
      .then(function (r) {
        return r.json().catch(function () { return {}; }).then(function (data) {
          if (r.status === 401 && session) { signOut(); }
          if (!r.ok) throw new Error(data.error || 'Something went wrong. Please try again.');
          return data;
        });
      });
  }

  // ── Sign-in ──
  function signOut() {
    session = null;
    store(null);
    $('app').classList.add('hide');
    $('bar').classList.add('hide');
    $('signin').classList.remove('hide');
    $('signerr').textContent = 'Your session ended. Sign in again.';
  }
  $('send').addEventListener('click', function () {
    $('signerr').textContent = '';
    $('send').disabled = true;
    api('POST', '/otp/send', { token: token }).then(function (r) {
      $('sentto').textContent = 'Code sent to ' + r.mobile + '.';
      $('codebox').classList.remove('hide');
      $('send').textContent = 'Send again';
      $('otp').focus();
    }).catch(function (e) { $('signerr').textContent = e.message; })
      .then(function () { $('send').disabled = false; });
  });
  $('verify').addEventListener('click', function () {
    $('signerr').textContent = '';
    $('verify').disabled = true;
    api('POST', '/otp/verify', { token: token, otp: $('otp').value.trim() }).then(function (r) {
      session = r.access_token;
      store(session);
      start();
    }).catch(function (e) { $('signerr').textContent = e.message; })
      .then(function () { $('verify').disabled = false; });
  });

  // ── Tabs ──
  Array.prototype.forEach.call(document.querySelectorAll('nav button'), function (b) {
    b.addEventListener('click', function () { show(b.getAttribute('data-tab')); });
  });
  function show(tab) {
    Array.prototype.forEach.call(document.querySelectorAll('nav button'), function (b) {
      b.classList.toggle('on', b.getAttribute('data-tab') === tab);
    });
    ['order', 'orders', 'account'].forEach(function (t) { $('tab-' + t).classList.toggle('hide', t !== tab); });
    $('bar').classList.toggle('hide', tab !== 'order');
    if (tab === 'orders') loadOrders();
    if (tab === 'account') loadAccount();
  }

  function start() {
    $('signin').classList.add('hide');
    $('app').classList.remove('hide');
    api('GET', '/me').then(function (me) {
      $('co').textContent = me.company_name || 'Your supplier';
      $('who').textContent = me.shop_name + (me.company_phone ? ' · Supplier: ' + me.company_phone : '');
      gst = me.gst;
      return api('GET', '/catalogue');
    }).then(function (c) { catalogue = c; renderCatalogue(); show('order'); })
      .catch(function (e) { $('tab-order').textContent = e.message; });
  }

  // ── Order ──
  function renderCatalogue() {
    var box = $('tab-order');
    box.textContent = '';
    if (!catalogue.length) {
      box.appendChild(el('div', { cls: 'card', text: 'No products are available to order here yet. Please call your supplier.' }));
      return;
    }
    var search = el('input', { placeholder: 'Search products', type: 'search' });
    box.appendChild(search);
    var list = el('div');
    box.appendChild(list);
    function draw() {
      var q = search.value.trim().toLowerCase();
      list.textContent = '';
      catalogue.filter(function (p) { return !q || p.product_name.toLowerCase().indexOf(q) >= 0; }).forEach(function (p) {
        var card = el('div', { cls: 'card prod' }, [el('h3', { text: p.product_name })]);
        p.units.forEach(function (u) {
          var c = cart[u.sub_item_id] || { quantity: 0, loose_qty: 0 };
          var boxes = el('input', { cls: 'qty', type: 'number', min: '0', inputmode: 'numeric', value: c.quantity || '' });
          var pcs = u.qty_per_box ? el('input', { cls: 'qty', type: 'number', min: '0', inputmode: 'numeric', value: c.loose_qty || '' }) : null;
          function changed() {
            var n = Math.max(0, parseInt(boxes.value, 10) || 0);
            var l = pcs ? Math.max(0, parseInt(pcs.value, 10) || 0) : 0;
            if (pcs && u.qty_per_box && l >= u.qty_per_box) { n += Math.floor(l / u.qty_per_box); l %= u.qty_per_box; boxes.value = n; pcs.value = l || ''; }
            if (n || l) cart[u.sub_item_id] = { quantity: n, loose_qty: l, price: u.price, qty_per_box: u.qty_per_box };
            else delete cart[u.sub_item_id];
            summary();
          }
          boxes.addEventListener('input', changed);
          if (pcs) pcs.addEventListener('input', changed);
          var what = el('div', { cls: 'what' }, [
            el('div', { text: unitName(u) || 'Each' }),
            el('div', { cls: 'muted', text: rs(u.price) + (u.qty_per_box ? ' per box of ' + u.qty_per_box : '') + (u.mrp ? ' · MRP ' + rs(u.mrp) : '') }),
          ]);
          card.appendChild(el('div', { cls: 'unit' }, [
            what,
            el('div', {}, [el('label', { text: u.qty_per_box ? 'Boxes' : 'Qty' }), boxes]),
            pcs && el('div', {}, [el('label', { text: 'Pieces' }), pcs]),
          ]));
        });
        list.appendChild(card);
      });
    }
    search.addEventListener('input', draw);
    draw();
    var notes = el('textarea', { id: 'notes', rows: '2', maxlength: '500', placeholder: 'Note for your supplier (optional)' });
    box.appendChild(el('div', { cls: 'card' }, [notes]));
    summary();
  }

  function summary() {
    var keys = Object.keys(cart);
    var est = keys.reduce(function (s, k) {
      var c = cart[k];
      return s + (c.qty_per_box ? c.price * (c.quantity * c.qty_per_box + c.loose_qty) / c.qty_per_box : c.price * c.quantity);
    }, 0);
    $('count').textContent = keys.length + (keys.length === 1 ? ' item' : ' items');
    $('est').textContent = keys.length ? 'About ' + rs(est) + (gst ? ' before GST' : '') : 'Enter quantities to order';
    $('place').disabled = !keys.length;
  }

  $('place').addEventListener('click', function () {
    var items = Object.keys(cart).map(function (k) { return { sub_item_id: Number(k), quantity: cart[k].quantity, loose_qty: cart[k].loose_qty }; });
    $('place').disabled = true;
    api('POST', '/orders', { items: items, notes: ($('notes') && $('notes').value.trim()) || null }).then(function (r) {
      cart = {};
      renderCatalogue();
      alert('Order sent (' + rs(r.total) + '). Your supplier will confirm it.');
      show('orders');
    }).catch(function (e) { alert(e.message); summary(); });
  });

  // ── My orders ──
  var LABEL = { pending: 'Waiting', accepted: 'Confirmed', rejected: 'Not accepted', cancelled: 'Cancelled' };
  var ORDER = { booked: 'Booked', invoiced: 'Invoiced', delivered: 'Delivered', cancelled: 'Order cancelled' };
  function loadOrders() {
    var box = $('tab-orders');
    box.textContent = 'Loading…';
    api('GET', '/orders').then(function (rows) {
      box.textContent = '';
      if (!rows.length) { box.appendChild(el('div', { cls: 'card', text: 'No online orders yet.' })); return; }
      rows.forEach(function (o) {
        var card = el('div', { cls: 'card' }, [
          el('div', { cls: 'row' }, [
            el('b', { text: dmy(o.created_at) + ' · ' + rs(o.total) }),
            el('span', { cls: 'chip ' + o.status, text: o.order_status ? ORDER[o.order_status] : LABEL[o.status] }),
          ]),
          el('div', { cls: 'muted', text: o.items.map(function (l) { return (l.product_name || '') + ' ' + unitName(l) + ' × ' + qtyName(l); }).join(', ') }),
          o.reject_reason ? el('div', { cls: 'err', text: o.reject_reason }) : null,
          o.notes ? el('div', { cls: 'muted', text: 'Note: ' + o.notes }) : null,
        ]);
        if (o.status === 'pending') {
          var cancel = el('button', { cls: 'ghost', type: 'button', text: 'Cancel order', style: 'margin-top:8px' });
          cancel.addEventListener('click', function () {
            if (!confirm('Cancel this order?')) return;
            api('POST', '/orders/' + o.portal_order_id + '/cancel').then(loadOrders).catch(function (e) { alert(e.message); });
          });
          card.appendChild(cancel);
        }
        box.appendChild(card);
      });
    }).catch(function (e) { box.textContent = e.message; });
  }

  // ── Account ──
  var KIND = { invoice: 'Invoice', receipt: 'Payment', credit_note: 'Credit note' };
  function loadAccount() {
    var box = $('tab-account');
    box.textContent = 'Loading…';
    api('GET', '/account').then(function (a) {
      box.textContent = '';
      box.appendChild(el('div', { cls: 'card' }, [
        el('div', { cls: 'muted', text: 'Balance due' }),
        el('div', { style: 'font-size:24px;font-weight:700', text: rs(a.balance) }),
        a.credit_limit != null ? el('div', { cls: 'muted', text: 'Credit limit ' + rs(a.credit_limit) }) : null,
      ]));
      var head = el('tr', {}, [el('th', { text: 'Date' }), el('th', { text: 'Document' }), el('th', { cls: 'r', text: 'Debit' }),
        el('th', { cls: 'r', text: 'Credit' }), el('th', { cls: 'r', text: 'Balance' })]);
      var body = el('tbody', {}, [el('tr', {}, [el('td', { text: dmy(a.from) }), el('td', { text: 'Opening balance' }),
        el('td'), el('td'), el('td', { cls: 'r', text: rs(a.opening) })])]);
      a.rows.forEach(function (r) {
        body.appendChild(el('tr', {}, [el('td', { text: dmy(r.date) }), el('td', { text: (KIND[r.kind] || r.kind) + ' ' + (r.no || '') }),
          el('td', { cls: 'r', text: Number(r.debit) ? rs(r.debit) : '' }), el('td', { cls: 'r', text: Number(r.credit) ? rs(r.credit) : '' }),
          el('td', { cls: 'r', text: rs(r.balance) })]));
      });
      box.appendChild(el('div', { cls: 'card' }, [el('b', { text: 'Statement (last 90 days)' }),
        el('table', {}, [el('thead', {}, [head]), body])]));
      var inv = el('div', { cls: 'card' }, [el('b', { text: 'Invoices' })]);
      if (!a.invoices.length) inv.appendChild(el('div', { cls: 'muted', text: 'No invoices yet.' }));
      a.invoices.forEach(function (i) {
        var row = el('div', { cls: 'row', style: 'padding:6px 0;border-top:1px solid #e5e7eb' }, [
          el('span', { text: i.invoice_no + ' · ' + dmy(i.invoice_date) + ' · ' + rs(i.total) }),
        ]);
        if (i.url && /^https?:\/\//.test(i.url)) row.appendChild(el('a', { href: i.url, target: '_blank', rel: 'noopener', text: 'View' }));
        inv.appendChild(row);
      });
      box.appendChild(inv);
    }).catch(function (e) { box.textContent = e.message; });
  }

  session = stored();
  if (session) start();
})();
