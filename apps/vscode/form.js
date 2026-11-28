// Loaded by the portal on this app's form (the portal wraps it in a function of its own).
// The Notebooks page links here with ?notebook=<id>: choose that notebook in the form, if it is one of
// the choices offered. Anything else in the address is ignored.
// Runs before the portal sets up its own form behaviour, which then sees the chosen value (and, in
// RStudio, sets the R to match it).
var wanted = new URLSearchParams(window.location.search).get('notebook');
var select = document.getElementById('batch_connect_session_context_notebook');
if (wanted && select) {
  var match = Array.prototype.find.call(select.options, function (o) { return o.value === wanted; });
  if (match) {
    select.value = wanted;
    // The example notebooks run on 1 CPU and 4 GB; raise the form's values to that if they are lower.
    [['cores', 1], ['memory_gb', 4]].forEach(function (pair) {
      var field = document.getElementById('batch_connect_session_context_' + pair[0]);
      if (field && Number(field.value) < pair[1]) field.value = pair[1];
    });
  }
}
