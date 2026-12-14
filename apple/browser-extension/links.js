const id = "[a-zA-Z0-9._-]+";
const supportedPath = new RegExp(
  `^/(?:|(?:track|artist)/[0-9]+/?|album/[0-9]+(?:/track/[0-9]+)?/?|(?:playlists|genre)/${id}/?|users/${id}/playlists/${id}/?)$`
);

function volnaURL(url) {
  if (url.origin !== "https://music.yandex.ru" ||
      url.username || url.password || url.href.includes("#")) {
    return null;
  }

  if (!supportedPath.test(url.pathname)) return null;

  const destination = new URL("volna://open");
  destination.searchParams.set("url", url.href);
  return destination.href;
}

window.addEventListener("click", (event) => {
  if (!event.isTrusted || event.defaultPrevented || event.button !== 0 ||
      event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;

  const link = event.composedPath().find((node) => node instanceof HTMLAnchorElement);
  if (!link?.hasAttribute("href") || link.hasAttribute("download")) return;

  const url = URL.parse(link.href, document.baseURI);
  const destination = url && volnaURL(url);
  if (!destination) return;

  event.preventDefault();
  event.stopImmediatePropagation();
  window.location.assign(destination);
}, { capture: true });
