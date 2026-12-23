// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html";
// Establish Phoenix Socket and LiveView configuration.
import { Socket } from "phoenix";
import { LiveSocket } from "phoenix_live_view";
import topbar from "../vendor/topbar";

let csrfToken = document
  .querySelector("meta[name='csrf-token']")
  .getAttribute("content");
let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: { _csrf_token: csrfToken },
});

// Show progress bar on live navigation and form submits
topbar.config({ barColors: { 0: "#29d" }, shadowColor: "rgba(0, 0, 0, .3)" });
window.addEventListener("phx:page-loading-start", (_info) => topbar.show(300));
window.addEventListener("phx:page-loading-stop", (_info) => topbar.hide());

// Shift-clicking a sortable table header adds that column to the current sort
// (see sort_link in core_components.ex) instead of opening a new window.
document.addEventListener("click", (event) => {
  const link = event.target.closest("a[data-additive-href]");

  if (link && event.shiftKey) {
    event.preventDefault();
    window.location.assign(link.dataset.additiveHref);
  }
});

// Pressing a single key follows the link that declares it with
// aria-keyshortcuts, such as "n" for New Episodic on the Episodics index, or
// "e", "a", and "d" for Episodics, Artists, and Documents on every page.
// Keys typed into a field, or pressed with a modifier, are left alone.
document.addEventListener("keydown", (event) => {
  if (event.ctrlKey || event.metaKey || event.altKey || event.repeat) return;

  const target = event.target;
  if (target.isContentEditable || target.closest("input, textarea, select")) {
    return;
  }

  const link = document.querySelector(
    `a[aria-keyshortcuts="${CSS.escape(event.key)}"]`,
  );

  if (link) {
    event.preventDefault();
    window.location.assign(link.href);
  }
});

// connect if there are any LiveViews on the page
liveSocket.connect();

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket;
