// Print button of the public invoice page (src/lib/invoiceHtml.js). A file,
// not inline, because the CSP is script-src 'self'.
// In-app browsers (WhatsApp, Instagram) ignore window.print(): no
// 'beforeprint' within a second means it was ignored, so say how to open the
// page in the phone's browser.
(function () {
  var printed = false;
  addEventListener('beforeprint', function () { printed = true; });
  document.getElementById('vt-print').addEventListener('click', function () {
    printed = false;
    try { window.print(); } catch (e) { /* shown below */ }
    setTimeout(function () {
      if (!printed) document.getElementById('vt-open').style.display = 'block';
    }, 1000);
  });
})();
