// Turns the plain Fancyindex table into a small file manager. Every folder keeps
// its own URL, and without JavaScript the server's table stays usable.
(() => {
  const root = document.documentElement;
  const main = document.querySelector("#listing");
  const heading = document.querySelector("#path");
  const siteName = window.location.host;
  const themeKey = "blobs-theme";
  const viewKey = "blobs-view";
  // Needs a sign-in: see services/http/blobs-auth.nix.
  const protectedPath = "/private/";
  const widthsKey = "blobs-widths";
  const systemDark = window.matchMedia("(prefers-color-scheme: dark)");

  const svg = (body, className = "") =>
    `<svg class="${className}" viewBox="0 0 24 24" aria-hidden="true">${body}</svg>`;
  const page = '<path class="tint" d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4"/>';
  const icons = {
    up: svg('<path d="M12 19V5m-6 6 6-6 6 6"/>'),
    down: svg('<path d="M12 5v14m-6-6 6 6 6-6"/>'),
    chevron: svg('<path d="m9 5 7 7-7 7"/>', "chevron"),
    parent: svg('<path d="M9 5 4 10l5 5M4 10h10a5 5 0 0 1 5 5v4"/>'),
    download: svg('<path d="M12 4v11m-5-5 5 5 5-5M5 20h14"/>'),
    open: svg('<path d="M13 5h6v6M19 5l-9 9M10 6H5v13h13v-5"/>'),
    folder: svg('<path d="M3 6h6l2 3h10v10H3z"/>'),
    info: svg('<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-8.5v.1"/>'),
    link: svg('<path d="M10 14a4 4 0 0 0 6 0l3-3a4 4 0 0 0-6-6l-1 1M14 10a4 4 0 0 0-6 0l-3 3a4 4 0 0 0 6 6l1-1"/>'),
    terminal: svg('<path d="m5 7 5 5-5 5M12 18h7"/>'),
    text: svg('<path d="M5 6h14M12 6v13"/>'),
    hash: svg('<path d="M9 4 7 20M17 4l-2 16M4 9h16M4 15h16"/>'),
    refresh: svg('<path d="M20 11a8 8 0 0 0-14-4L4 9m0-5v5h5M4 13a8 8 0 0 0 14 4l2-2m0 5v-5h-5"/>'),
    more: svg('<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="3"/>'),
    close: svg('<path d="m6 6 12 12M18 6 6 18"/>'),
    theme: svg('<circle cx="12" cy="12" r="9"/><path d="M12 3v18a9 9 0 0 0 0-18z" fill="currentColor"/>'),
    lock: svg('<rect class="tint" x="5" y="11" width="14" height="9" rx="1.5"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>'),
    grid: svg('<path d="M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z"/>'),
    list: svg('<path d="M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01"/>'),
    signIn: svg('<path d="M14 4h5v16h-5M4 12h11m-4-4 4 4-4 4"/>'),
    signOut: svg('<path d="M10 4H5v16h5M9 12h11m-4-4 4 4-4 4"/>'),
  };

  // [label, icon body, extensions]
  const types = {
    folder: ["Folder", '<path class="tint" d="M3 6h6l2 3h10v10H3z"/>', ""],
    disk: ["Disk image", '<path class="tint" d="M9 3h9v18H6V6z"/><path d="M10 6v3m3-3v3m3-3v3M9 16h6"/>', "img iso qcow2 vmdk vdi vhd vhdx raw dmg wic simg"],
    archive: ["Archive", '<rect class="tint" x="3" y="4" width="18" height="5" rx="1"/><path class="tint" d="M5 9h14v11H5z"/><path d="M10 13h4"/>', "zst zip gz tgz xz txz bz2 tbz 7z rar tar lz4 lzma br cpio squashfs"],
    package: ["Package", '<path class="tint" d="m12 3 8 4.5v9L12 21l-8-4.5v-9z"/><path d="m4 7.5 8 4.5 8-4.5M12 12v9M8 5.2l8 4.6"/>', "deb rpm nar narinfo flatpak appimage snap jar whl crx xpi msi exe ipk"],
    android: ["Android app", '<path class="tint" d="M3 18a9 9 0 0 1 18 0z"/><path d="M7.5 10.3 5.5 7m11 3.3 2-3.3"/><path d="M8.5 14.5h.01M15.5 14.5h.01" stroke-width="2.4"/>', "apk apks xapk aab"],
    image: ["Image", '<rect class="tint" x="3" y="5" width="18" height="14" rx="1.5"/><circle class="solid" cx="8.5" cy="10" r="1.6"/><path d="m4 18 5-4 3 2.5 4-4.5 5 5"/>', "png jpg jpeg gif webp avif svg bmp ico heic tif tiff"],
    video: ["Video", '<rect class="tint" x="3" y="5" width="18" height="14" rx="2"/><path class="solid" d="M10 8.8v6.4l5.4-3.2z"/>', "mp4 webm mkv mov avi m4v ogv"],
    audio: ["Audio", '<path d="M9 17V6l10-2v11"/><circle class="tint" cx="6.5" cy="17" r="2.5"/><circle class="tint" cx="16.5" cy="15" r="2.5"/>', "mp3 flac ogg opus wav m4a aac"],
    code: ["Code", `${page}<path d="m10.5 11.5-2 2.5 2 2.5m3-5 2 2.5-2 2.5"/>`, "c h cpp rs go py js ts sh bash zsh nix lua java kt css html xml json yaml yml toml ini conf cfg patch diff sql dts"],
    pdf: ["Document", `${page}<path d="M9 17v-5h1.5a1.5 1.5 0 0 1 0 3H9"/>`, "pdf epub doc docx odt ods xls xlsx ppt pptx"],
    key: ["Key or certificate", '<circle class="tint" cx="8" cy="15" r="4.5"/><path d="m11.3 11.7 8-8m-3 3 3 3"/>', "pem crt cer key pub gpg asc sig age p12"],
    checksum: ["Checksums", `${page}<path d="m11 10.5-.8 7m3.6-7-.8 7M9 12.5h6.3M8.7 15.5H15"/>`, "sha256 sha256sum sha512 sha512sum sha1 md5 md5sum b3"],
    text: ["Text", `${page}<path d="M9 11h6m-6 3h6m-6 3h4"/>`, "txt md log csv tsv rst nfo"],
    binary: ["File", page, ""],
  };
  const typeByExtension = new Map(
    Object.entries(types).flatMap(([type, [, , extensions]]) =>
      extensions.split(" ").filter(Boolean).map((extension) => [extension, type])),
  );
  const compressed = new Set(["zst", "gz", "xz", "bz2", "lz4", "lzma", "br"]);
  const thumbTypes = /\.(png|jpe?g|gif|webp|avif|svg|bmp|ico)$/i;
  const playableVideo = /\.(mp4|webm|m4v|mov|ogv)$/i;
  const units = ["B", "KiB", "MiB", "GiB", "TiB"];
  const months = "JanFebMarAprMayJunJulAugSepOctNovDec";
  const thumbLimit = 3 * 1024 ** 2;
  const imageLimit = 25 * 1024 ** 2;

  let path = decodePath(window.location.pathname);
  let current = [];
  let ancestors = [];
  let selected = null;
  let view = "grid";
  try {
    if (localStorage.getItem(viewKey) === "list") view = "list";
  } catch {
    // Without storage every visit starts with the icons.
  }
  let sortKey = "name";
  let sortOrder = 1;
  let navigation = 0;
  let menuOwner = null;
  let toastTimer;
  const cache = new Map();
  let widths = {};
  try {
    widths = JSON.parse(localStorage.getItem(widthsKey)) ?? {};
  } catch {
    // Default widths.
  }

  const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });
  const escape = (value) =>
    String(value).replace(/[&<>"']/g, (character) => `&#${character.charCodeAt(0)};`);
  const plural = (count, word) => `${count} ${word}${count === 1 ? "" : "s"}`;

  function decodePath(value) {
    try {
      return decodeURIComponent(value);
    } catch {
      return value;
    }
  }

  function fileType(name) {
    if (/^(sha\d+|md5|b2|b3)sums?$/i.test(name)) return "checksum";
    const parts = name.toLowerCase().split(".");
    if (parts.length < 2) return "binary";
    const extension = parts.at(-1);
    // An .img.zst is a disk image first, an archive second.
    if (compressed.has(extension) && typeByExtension.get(parts.at(-2)) === "disk") return "disk";
    return typeByExtension.get(extension) ?? "binary";
  }

  // Folders whose name says what is in them carry that type's sign.
  const folderSigns = {
    android: types.android[1],
    apk: types.android[1],
    fonts: icons.text,
    images: types.image[1],
    img: types.image[1],
    iso: types.disk[1],
    music: types.audio[1],
    videos: types.video[1],
  };

  // The large drawings of the icon view: a filled folder, or a sheet with the
  // sign of its type and its extension.
  function artHtml(entry) {
    const sign = (body, x, y, scale, className = "") =>
      `<g class="type type-${entry.type}${className}" transform="translate(${x} ${y}) scale(${scale})">${body}</g>`;
    if (entry.folder) {
      const body = entry.path === protectedPath ? icons.lock : folderSigns[entry.name.toLowerCase()];
      return `<svg class="art" viewBox="0 0 96 96" aria-hidden="true"><path class="back" d="M4 20a8 8 0 0 1 8-8h20c5 0 6 9 12 9h40a8 8 0 0 1 8 8v48a8 8 0 0 1-8 8H12a8 8 0 0 1-8-8z"/><path class="front" d="M4 41a7 7 0 0 1 7-7h28c5 0 6-6 12-6h34a7 7 0 0 1 7 7v41a8 8 0 0 1-8 8H12a8 8 0 0 1-8-8z"/>${body ? sign(body.replace(/<\/?svg[^>]*>/g, ""), 27.6, 38.6, 1.7) : ""}</svg>`;
    }
    const body = types[entry.type][1];
    const onPage = body.startsWith(page);
    const extension = /\.([a-z0-9]{1,6})$/i.exec(entry.name)?.[1].toLowerCase() ?? "";
    return `<svg class="art" viewBox="0 0 96 96" aria-hidden="true"><path class="sheet" d="M22 4h34l24 24v57a7 7 0 0 1-7 7H22a7 7 0 0 1-7-7V11a7 7 0 0 1 7-7z"/><path class="fold" d="M56 4l24 24H63a7 7 0 0 1-7-7z"/>${onPage ? sign(body.slice(page.length), 11.5, 7, 3, " page") : sign(body, 25, 27, 1.88)}${extension ? `<text x="47.5" y="84">${extension}</text>` : ""}</svg>`;
  }

  const typeIcon = (type) => svg(types[type][1], `type type-${type}`);

  function parseSize(value) {
    const match = value.trim().match(/^([\d.]+)\s*(B|KiB|MiB|GiB|TiB)$/);
    return match ? Number(match[1]) * 1024 ** units.indexOf(match[2]) : 0;
  }

  function formatSize(bytes) {
    let size = bytes;
    let unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit += 1;
    }
    return `${size.toFixed(unit === 0 || size >= 100 ? 0 : 1)} ${units[unit]}`;
  }

  function parseListing(doc, base) {
    return [...doc.querySelectorAll("#list tbody tr")].flatMap((row) => {
      const link = row.querySelector("td.link a");
      const href = link?.getAttribute("href");
      if (!href || href.startsWith("..")) return [];
      const url = new URL(href, base);
      const folder = url.pathname.endsWith("/");
      const name = link.getAttribute("title") || link.textContent.replace(/\/$/, "");
      const size = row.querySelector("td.size")?.textContent.trim() ?? "";
      const date = (row.querySelector("td.date")?.textContent.trim() ?? "").replace(
        /-([A-Z][a-z]{2})-/,
        (_, month) => `-${String(months.indexOf(month) / 3 + 1).padStart(2, "0")}-`,
      );
      return [{
        name,
        folder,
        url: url.href,
        path: decodePath(url.pathname),
        bytes: folder ? 0 : parseSize(size),
        size: folder ? "" : size,
        date,
        type: folder ? "folder" : fileType(name),
      }];
    });
  }

  // Folders with their own index page, and /private/ when signed out, are not
  // listings: those return null and the browser opens them normally.
  async function load(url) {
    const cached = cache.get(url);
    if (cached && Date.now() - cached.time < 30_000) return cached.entries;
    try {
      const response = await fetch(url, { headers: { Accept: "text/html" } });
      if (!response.ok || response.redirected) return null;
      const doc = new DOMParser().parseFromString(await response.text(), "text/html");
      if (!doc.querySelector("#list")) return null;
      const entries = parseListing(doc, url);
      cache.set(url, { entries, time: Date.now() });
      return entries;
    } catch {
      return null;
    }
  }

  function sorted(entries) {
    return [...entries].sort((a, b) => {
      if (a.folder !== b.folder) return a.folder ? -1 : 1;
      let order = 0;
      if (sortKey === "size") order = a.bytes - b.bytes;
      if (sortKey === "date") order = a.date.localeCompare(b.date);
      return order * sortOrder || collator.compare(a.name, b.name) * (sortKey === "name" ? sortOrder : 1);
    });
  }

  // Shorten long names in the middle, so that hash and extension stay visible.
  function nameHtml(name) {
    const tail = name.length > 26 ? 16 : 0;
    const split = name.length - tail;
    return `<span class="name" title="${escape(name)}"><span>${escape(name.slice(0, split))}</span><span>${escape(name.slice(split))}</span></span>`;
  }

  // Marks the folder that needs a sign-in, not everything below it.
  function badgeHtml(folderPath, compact = false) {
    if (folderPath !== protectedPath) return "";
    const title = "Protected: only opens after signing in";
    return compact
      ? `<span class="lock" role="img" aria-label="Protected" title="${title}">${icons.lock}</span>`
      : `<span class="badge" title="${title}">${icons.lock}Protected</span>`;
  }

  // The same for the icon view, where a name has up to three lines.
  function labelHtml(name) {
    const short = name.length > 46 ? `${name.slice(0, 22)}…${name.slice(-20)}` : name;
    return `<span class="label" title="${escape(name)}">${escape(short)}</span>`;
  }

  const fallbackIcon = (entry) => (view === "grid" ? artHtml(entry) : typeIcon(entry.type));

  function entryIcon(entry, thumbnails) {
    if (thumbnails && thumbTypes.test(entry.name) && entry.bytes <= thumbLimit) {
      return `<img class="thumb" src="${escape(entry.url)}" alt="" loading="lazy" decoding="async">`;
    }
    return fallbackIcon(entry);
  }

  const segments = () => path.split("/").filter(Boolean);
  const folderUrl = (names) =>
    `${window.location.origin}/${names.map((name) => `${encodeURIComponent(name)}/`).join("")}`;
  const parentUrl = () => folderUrl(segments().slice(0, -1));

  // Page skeleton
  const filter = document.createElement("input");
  filter.type = "search";
  filter.placeholder = "Filter this folder";
  filter.setAttribute("aria-label", "Filter this folder");
  filter.autocomplete = "off";
  filter.spellcheck = false;

  const themeButton = document.createElement("button");
  themeButton.type = "button";
  themeButton.className = "icon-button";
  themeButton.innerHTML = icons.theme;

  const viewButton = document.createElement("button");
  viewButton.type = "button";
  viewButton.className = "icon-button";

  // Signing in is only needed for /private/. The link appears once it is known
  // whether there is a session (see services/http/blobs-auth.nix).
  const account = document.createElement("a");
  account.className = "icon-button";
  account.hidden = true;
  document.querySelector(".topbar").append(filter, viewButton, account, themeButton);

  async function showAccount() {
    try {
      const response = await fetch("/oauth2/userinfo", { cache: "no-store" });
      if (!response.ok) return;
      const user = response.status === 200 ? await response.json() : null;
      const label = user ? `Sign out ${user.preferredUsername || user.email}` : "Sign in";
      account.innerHTML = user ? icons.signOut : icons.signIn;
      account.title = label;
      account.setAttribute("aria-label", label);
      account.dataset.account = user ? "sign_out" : "start";
      account.href = user ? "/oauth2/sign_out?rd=%2F" : "/oauth2/start?rd=%2F";
      account.hidden = false;
    } catch {
      // Without the sign-in service the public listing still works.
    }
  }

  const status = document.createElement("footer");
  status.className = "status";
  status.setAttribute("aria-live", "polite");
  main.after(status);

  const menu = document.createElement("div");
  menu.className = "menu";
  menu.setAttribute("role", "menu");
  menu.hidden = true;
  const toast = document.createElement("div");
  toast.className = "toast";
  toast.setAttribute("role", "status");
  toast.hidden = true;
  document.body.append(menu, toast);

  const isDark = () => (root.dataset.theme ? root.dataset.theme === "dark" : systemDark.matches);

  function labelTheme() {
    const label = `Switch to ${isDark() ? "light" : "dark"} mode`;
    themeButton.title = label;
    themeButton.setAttribute("aria-label", label);
  }

  const viewLabel = () => (view === "grid" ? "Show as list" : "Show as icons");

  function labelView() {
    viewButton.innerHTML = icons[view === "grid" ? "list" : "grid"];
    viewButton.title = viewLabel();
    viewButton.setAttribute("aria-label", viewLabel());
  }

  function toggleView() {
    view = view === "grid" ? "list" : "grid";
    try {
      localStorage.setItem(viewKey, view);
    } catch {
      // The view still changes for this page when storage is unavailable.
    }
    labelView();
    main.querySelector(".current").innerHTML = tableHtml();
    main.querySelector('.current tr[aria-selected="true"]')?.scrollIntoView({ block: "nearest" });
  }

  function toggleTheme() {
    root.dataset.theme = isDark() ? "light" : "dark";
    try {
      localStorage.setItem(themeKey, root.dataset.theme);
    } catch {
      // The theme still changes for this page when storage is unavailable.
    }
    labelTheme();
  }

  // Pane widths, by pane: "tree" or "details".
  const widthStyle = (pane) => (Number(widths[pane]) > 0 ? ` style="--width: ${Number(widths[pane])}px"` : "");
  const resizerHtml = (pane) =>
    `<div class="resizer" role="separator" aria-orientation="vertical" tabindex="0" data-resize="${pane}" aria-label="Resize ${pane === "details" ? "details" : "folders"}" title="Drag to resize, double-click to reset"></div>`;
  const resizedPane = (handle) =>
    (handle.dataset.resize === "details" ? handle.nextElementSibling : handle.previousElementSibling);

  function setWidth(handle, width) {
    const pane = handle.dataset.resize;
    const element = resizedPane(handle);
    if (width === null) {
      delete widths[pane];
      element.style.removeProperty("--width");
      return;
    }
    // Grow only into the table's spare room, so nothing is pushed off screen.
    const table = main.querySelector(".current");
    const spare = table.clientWidth - parseFloat(getComputedStyle(table).minWidth);
    const min = pane === "details" ? 280 : 140;
    const max = Math.max(min, element.getBoundingClientRect().width + Math.max(0, spare));
    widths[pane] = Math.round(Math.max(min, Math.min(max, width)));
    element.style.setProperty("--width", `${widths[pane]}px`);
  }

  function saveWidths() {
    try {
      localStorage.setItem(widthsKey, JSON.stringify(widths));
    } catch {
      // The widths still apply until the page is reloaded.
    }
  }

  main.addEventListener("pointerdown", (event) => {
    const handle = event.target.closest("[data-resize]");
    if (!handle || event.button) return;
    const startX = event.clientX;
    const startWidth = resizedPane(handle).getBoundingClientRect().width;
    const direction = handle.dataset.resize === "details" ? -1 : 1;
    let moved = false;
    handle.setPointerCapture(event.pointerId);
    handle.classList.add("dragging");
    root.classList.add("resizing");

    const move = ({ clientX }) => {
      if (!moved && Math.abs(clientX - startX) < 3) return;
      moved = true;
      setWidth(handle, startWidth + (clientX - startX) * direction);
    };
    const stop = () => {
      handle.removeEventListener("pointermove", move);
      handle.classList.remove("dragging");
      root.classList.remove("resizing");
      if (moved) saveWidths();
    };
    handle.addEventListener("pointermove", move);
    handle.addEventListener("lostpointercapture", stop, { once: true });
  });

  function renderHeading() {
    const names = segments();
    heading.innerHTML = [
      `<a href="/">${escape(siteName)}</a>`,
      ...names.map((name, index) =>
        `<i>/</i><a href="${escape(folderUrl(names.slice(0, index + 1)))}">${escape(name)}</a>`),
      ` ${badgeHtml(path.startsWith(protectedPath) ? protectedPath : "")}`,
    ].join("");
    document.title = names.length ? `${names.at(-1)} - ${siteName}` : siteName;
  }

  const visibleEntries = () => {
    const query = filter.value.trim().toLocaleLowerCase();
    return sorted(current.filter((entry) => entry.name.toLocaleLowerCase().includes(query)));
  };

  function tableHtml() {
    const entries = visibleEntries();
    const heads = [["name", "Name", "link"], ["size", "Size", "size"], ["date", "Modified", "date"]].map(([key, label, className]) => {
      const active = key === sortKey;
      const direction = sortOrder > 0 ? "ascending" : "descending";
      return `<th class="${className}" aria-sort="${active ? direction : "none"}"><button type="button" data-sort="${key}">${label}${active ? icons[sortOrder > 0 ? "up" : "down"] : ""}</button></th>`;
    }).join("");
    const parent = path === "/" || filter.value
      ? ""
      : `<tr><td class="link"><a href="${escape(parentUrl())}">${view === "grid" ? icons.parent.replace('class=""', 'class="art up"') : icons.parent}<span>Parent folder</span></a></td><td class="size"></td><td class="date"></td><td class="more"></td></tr>`;
    const rows = entries.map((entry) => `<tr data-url="${escape(entry.url)}" aria-selected="${entry.url === selected?.url}">
      <td class="link"><a href="${escape(entry.url)}">${entryIcon(entry, true)}${view === "grid" ? labelHtml(entry.name) : nameHtml(entry.name)}${badgeHtml(entry.path)}</a></td>
      <td class="size">${escape(entry.size)}</td><td class="date">${escape(entry.date)}</td>
      <td class="more"><button class="icon-button" type="button" data-menu title="More actions" aria-label="More actions for ${escape(entry.name)}">${icons.more}</button></td></tr>`).join("");
    const empty = entries.length
      ? ""
      : `<p class="message">${filter.value ? "Nothing here matches that filter." : "This folder is empty."}</p>`;

    const files = entries.filter((entry) => !entry.folder);
    const folders = entries.length - files.length;
    status.textContent = [
      folders && plural(folders, "folder"),
      files.length && `${plural(files.length, "file")} (${formatSize(files.reduce((sum, file) => sum + file.bytes, 0))})`,
    ].filter(Boolean).join(", ") || "No items";

    return `<table class="${view}"><thead><tr>${heads}<th class="more"></th></tr></thead><tbody>${parent}${rows}</tbody></table>${empty}`;
  }

  function renderTable() {
    main.querySelector(".current").innerHTML = tableHtml();
  }

  // Folders along the current path, each level indented below its parent.
  function treeHtml() {
    if (!ancestors.length) return "";
    const names = segments();
    const level = (depth) => (ancestors[depth] ?? [])
      .filter((entry) => entry.folder)
      .sort((a, b) => collator.compare(a.name, b.name))
      .map((entry) => {
        const open = entry.path === `/${names.slice(0, depth + 1).join("/")}/`;
        const here = open && depth === names.length - 1;
        return `<li><a href="${escape(entry.url)}" data-url="${escape(entry.url)}" style="--depth: ${depth}"${open ? ' class="open"' : ""}${here ? ' aria-current="page"' : ""}>${icons.chevron}${typeIcon("folder")}${nameHtml(entry.name)}${badgeHtml(entry.path, true)}</a></li>${open && !here ? level(depth + 1) : ""}`;
      }).join("");
    return `<nav class="tree" aria-label="Folders"${widthStyle("tree")}><ul>${level(0)}</ul></nav>${resizerHtml("tree")}`;
  }

  function render() {
    renderHeading();
    main.innerHTML = `<div class="panes">${treeHtml()}<div class="current">${tableHtml()}</div></div>`;
    main.querySelector('.tree [aria-current="page"]')?.scrollIntoView({ block: "nearest" });
  }

  async function navigate(url, { push = true, focus = null } = {}) {
    navigation += 1;
    const token = navigation;
    const target = new URL(url, window.location.href);
    const names = decodePath(target.pathname).split("/").filter(Boolean);
    const [entries, ...above] = await Promise.all([
      load(target.origin + target.pathname),
      ...names.map((_, index) => load(folderUrl(names.slice(0, index)))),
    ]);
    if (token !== navigation) return;
    if (!entries) {
      window.location.assign(target.href);
      return;
    }
    if (push) window.history.pushState(null, "", target.pathname);
    path = decodePath(target.pathname);
    current = entries;
    ancestors = above.map((listing) => listing ?? []);
    selected = null;
    filter.value = "";
    render();
    if (focus) {
      const links = [...main.querySelectorAll(".current td.link a")];
      const link = links.find((item) => item.href === focus) ?? links.find((item) => item.closest("[data-url]")) ?? links[0];
      link?.focus();
    }
  }

  // Details pane
  const shellQuote = (value) => `'${value.replaceAll("'", "%27")}'`;
  // /private/ takes Basic Auth from command line clients.
  const auth = (entry) => (entry.path.startsWith(protectedPath) ? "-u USER " : "");
  const curlCommand = (entry) => `curl -fLO ${auth(entry)}${shellQuote(entry.url)}`;
  const wgetCommand = (entry) =>
    `wget -r -np -nH -R 'index.html*' ${auth(entry) ? "--user USER --ask-password " : ""}${shellQuote(entry.url)}`;

  function selectEntry(entry) {
    if (!entry || entry.url === selected?.url) return;
    selected = entry;
    main.querySelectorAll(".current tr[data-url]").forEach((row) => {
      row.setAttribute("aria-selected", String(row.dataset.url === entry.url));
    });
    removeDetails();
    const details = document.createElement("aside");
    details.className = "details";
    details.setAttribute("aria-label", "File details");
    details.innerHTML = `<div class="title"><h2>${escape(entry.name)}</h2><button class="icon-button" type="button" data-close title="Close details" aria-label="Close details">${icons.close}</button></div>
      <div class="preview">${typeIcon(entry.type)}</div>
      <dl><dt>Type</dt><dd>${types[entry.type][0]}</dd><dt>Size</dt><dd>${escape(entry.size)}</dd><dt>Modified</dt><dd>${escape(entry.date)}</dd></dl>
      <a class="action primary" href="${escape(entry.url)}" download>${icons.download}Download</a>
      <button class="action" type="button" data-copy="${escape(entry.url)}">${icons.link}Copy link</button>
      <button class="action" type="button" data-copy="${escape(curlCommand(entry))}">${icons.terminal}Copy curl command</button>`;
    if (widths.details > 0) details.style.setProperty("--width", `${Number(widths.details)}px`);
    const panes = main.querySelector(".panes");
    panes.insertAdjacentHTML("beforeend", resizerHtml("details"));
    panes.append(details);
    panes.scrollLeft = panes.scrollWidth;
    main.querySelector('.current tr[aria-selected="true"]')?.scrollIntoView({ block: "nearest" });
    fillPreview(entry, details.querySelector(".preview"));
    fillChecksum(entry, details);
  }

  function removeDetails() {
    main.querySelector(".details")?.remove();
    main.querySelector('[data-resize="details"]')?.remove();
  }

  function closeDetails() {
    if (!selected) return;
    const { url } = selected;
    selected = null;
    removeDetails();
    const row = [...main.querySelectorAll(".current tr[data-url]")].find((item) => item.dataset.url === url);
    row?.setAttribute("aria-selected", "false");
    row?.querySelector("a").focus();
  }

  async function fillPreview(entry, box) {
    let media;
    if (thumbTypes.test(entry.name) && entry.bytes <= imageLimit) {
      media = document.createElement("img");
      media.alt = `Preview of ${entry.name}`;
    } else if (playableVideo.test(entry.name)) {
      media = document.createElement("video");
      media.controls = true;
      media.preload = "metadata";
    } else if (entry.type === "audio") {
      media = document.createElement("audio");
      media.controls = true;
      media.preload = "none";
    }
    if (media) {
      media.addEventListener("error", () => { box.innerHTML = typeIcon(entry.type); });
      // The time offset makes browsers show a frame instead of an empty box.
      media.src = media.tagName === "VIDEO" ? `${entry.url}#t=0.1` : entry.url;
      box.replaceChildren(media);
      return;
    }

    const readable = ["text", "code", "checksum"].includes(entry.type)
      || (entry.type === "binary" && entry.bytes <= 64 * 1024);
    if (!readable || !entry.bytes) return;
    try {
      const response = await fetch(entry.url, { headers: { Range: "bytes=0-8191" } });
      // A server that ignores the range would send the whole file.
      if (response.status !== 206) {
        await response.body?.cancel();
        return;
      }
      const text = new TextDecoder().decode(await response.arrayBuffer());
      if (text.includes("\0") || !box.isConnected) return;
      const pre = document.createElement("pre");
      pre.tabIndex = 0;
      pre.textContent = text;
      box.replaceChildren(pre);
    } catch {
      // The type icon stays when there is no preview.
    }
  }

  // Shows the SHA-256 when the folder has a checksum file that lists this one.
  async function fillChecksum(entry, details) {
    const source = current.find((item) =>
      !item.folder && item.bytes <= 256 * 1024 && item.url !== entry.url
      && [`${entry.name}.sha256`, `${entry.name}.sha256sum`, "SHA256SUMS"].includes(item.name));
    if (!source) return;
    try {
      const response = await fetch(source.url);
      if (!response.ok) return;
      const lines = (await response.text()).split("\n").map((line) => line.match(/^([\da-f]{64})(?:\s+\*?(.+?))?\s*$/i));
      const sum = lines.find((match) =>
        match && (match[2] ? match[2].split("/").at(-1) === entry.name : source.name !== "SHA256SUMS"))?.[1].toLowerCase();
      if (!sum || !details.isConnected) return;
      details.querySelector("dl").insertAdjacentHTML("beforeend", `<dt>SHA-256</dt><dd><code>${sum}</code></dd>`);
      details.insertAdjacentHTML("beforeend", `<button class="action" type="button" data-copy="${sum}">${icons.hash}Copy SHA-256</button>`);
    } catch {
      // Checksums are optional.
    }
  }

  async function copy(text) {
    let copied = false;
    try {
      await navigator.clipboard.writeText(text);
      copied = true;
    } catch {
      // The site also answers on plain HTTP, where the clipboard API is missing.
      const field = document.createElement("textarea");
      field.value = text;
      field.style.position = "fixed";
      document.body.append(field);
      const focused = document.activeElement;
      field.select();
      copied = document.execCommand("copy");
      field.remove();
      focused?.focus?.();
    }
    toast.textContent = copied ? "Copied" : "Your browser blocked copying";
    toast.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { toast.hidden = true; }, 1600);
  }

  // Right-click menu
  function menuHtml(entry) {
    const link = (icon, label, url, attributes) =>
      `<a role="menuitem" tabindex="-1" href="${escape(url)}" ${attributes}>${icons[icon]}${label}</a>`;
    const button = (icon, label, attributes) =>
      `<button role="menuitem" tabindex="-1" type="button" ${attributes}>${icons[icon]}${label}</button>`;
    const copyItem = (icon, label, value) => button(icon, label, `data-copy="${escape(value)}"`);
    const newTab = 'target="_blank" rel="noopener"';

    if (!entry) {
      const here = { url: folderUrl(segments()), path };
      return [
        copyItem("link", "Copy link to this folder", here.url),
        copyItem("terminal", "Copy wget command", wgetCommand(here)),
        "<hr>",
        button("refresh", "Refresh", "data-refresh"),
        button(view === "grid" ? "list" : "grid", viewLabel(), "data-view-toggle"),
        button("theme", `Switch to ${isDark() ? "light" : "dark"} mode`, "data-theme-toggle"),
      ].join("");
    }
    if (entry.folder) {
      return [
        link("folder", "Open", entry.url, ""),
        link("open", "Open in new tab", entry.url, newTab),
        "<hr>",
        copyItem("link", "Copy link", entry.url),
        copyItem("text", "Copy name", entry.name),
        copyItem("terminal", "Copy wget command", wgetCommand(entry)),
      ].join("");
    }
    return [
      link("download", "Download", entry.url, "download"),
      link("open", "Open in new tab", entry.url, newTab),
      button("info", "Show details", `data-details="${escape(entry.url)}"`),
      "<hr>",
      copyItem("link", "Copy link", entry.url),
      copyItem("text", "Copy name", entry.name),
      copyItem("terminal", "Copy curl command", curlCommand(entry)),
    ].join("");
  }

  function openMenu(entry, x, y) {
    menuOwner = document.activeElement;
    menu.innerHTML = menuHtml(entry);
    menu.hidden = false;
    const { width, height } = menu.getBoundingClientRect();
    menu.style.left = `${Math.max(8, Math.min(x, window.innerWidth - width - 8))}px`;
    menu.style.top = `${Math.max(8, Math.min(y, window.innerHeight - height - 8))}px`;
    menu.querySelector("[role=menuitem]").focus();
  }

  function closeMenu(restoreFocus = false) {
    if (menu.hidden) return;
    menu.hidden = true;
    if (restoreFocus) menuOwner?.focus?.();
  }

  const entryFor = (element) => {
    const url = element.closest("[data-url]")?.dataset.url;
    return url && [...current, ...ancestors.flat()].find((entry) => entry.url === url);
  };

  document.addEventListener("contextmenu", (event) => {
    if (menu.contains(event.target)) {
      event.preventDefault();
      return;
    }
    closeMenu();
    // Shift + right click keeps the browser's own menu.
    if (event.shiftKey || !main.contains(event.target) || event.target.closest(".details")) return;
    event.preventDefault();
    let { clientX: x, clientY: y } = event;
    if (!x && !y) {
      const box = event.target.getBoundingClientRect();
      x = box.left + 24;
      y = box.bottom;
    }
    openMenu(entryFor(event.target), x, y);
  });

  document.addEventListener("pointerdown", (event) => {
    if (!menu.contains(event.target)) closeMenu();
  });
  window.addEventListener("blur", () => closeMenu());
  window.addEventListener("resize", () => closeMenu());
  main.addEventListener("scroll", () => closeMenu(), true);

  document.addEventListener("click", (event) => {
    const target = event.target.closest("a, button");
    if (!target) return;
    const inMenu = menu.contains(target);
    const { dataset } = target;

    if (dataset.account === "start") {
      // Come back to the folder shown now, then follow the link normally.
      target.href = `/oauth2/start?rd=${encodeURIComponent(window.location.pathname)}`;
    } else if (dataset.copy !== undefined) {
      closeMenu(true);
      copy(dataset.copy);
    } else if (target === viewButton || dataset.viewToggle !== undefined) {
      closeMenu(true);
      toggleView();
    } else if (target === themeButton || dataset.themeToggle !== undefined) {
      closeMenu(true);
      toggleTheme();
    } else if (dataset.sort) {
      sortOrder = sortKey === dataset.sort ? -sortOrder : dataset.sort === "name" ? 1 : -1;
      sortKey = dataset.sort;
      render();
      if (selected) {
        const entry = selected;
        selected = null;
        selectEntry(entry);
      }
      main.querySelector(`[data-sort="${sortKey}"]`).focus();
    } else if (dataset.menu !== undefined) {
      const box = target.getBoundingClientRect();
      openMenu(entryFor(target), box.right - 220, box.bottom);
    } else if (dataset.close !== undefined) {
      closeDetails();
    } else if (dataset.refresh !== undefined) {
      window.location.reload();
    } else if (dataset.details) {
      closeMenu(true);
      selectEntry(current.find((item) => item.url === dataset.details));
    } else if (target.tagName === "A") {
      if (event.button || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      if (inMenu) closeMenu();
      if (target.target || target.hasAttribute("download")) return;
      const url = new URL(target.href);
      if (url.origin !== window.location.origin) return;
      if (url.pathname.endsWith("/")) {
        event.preventDefault();
        navigate(url.href);
      } else {
        const entry = entryFor(target);
        if (!entry) return;
        event.preventDefault();
        selectEntry(entry);
      }
    }
  });

  main.addEventListener("dblclick", (event) => {
    const handle = event.target.closest("[data-resize]");
    if (handle) {
      setWidth(handle, null);
      saveWidths();
      return;
    }
    const entry = event.target.closest(".current td.link a") && entryFor(event.target);
    if (!entry || entry.folder) return;
    const link = document.createElement("a");
    link.href = entry.url;
    link.download = "";
    link.click();
  });

  main.addEventListener("error", (event) => {
    if (event.target.matches?.("img.thumb")) event.target.outerHTML = fallbackIcon(entryFor(event.target));
  }, true);

  document.addEventListener("keydown", (event) => {
    if (event.ctrlKey || event.metaKey || event.altKey) return;
    const { key } = event;

    if (!menu.hidden) {
      const items = [...menu.querySelectorAll("[role=menuitem]")];
      const index = items.indexOf(document.activeElement);
      const next = {
        ArrowDown: (index + 1) % items.length,
        ArrowUp: (index - 1 + items.length) % items.length,
        Home: 0,
        End: items.length - 1,
      }[key];
      if (next !== undefined) {
        event.preventDefault();
        items[next].focus();
      } else if (key === "Escape" || key === "Tab") {
        event.preventDefault();
        closeMenu(true);
      }
      return;
    }

    if (event.target.dataset?.resize && (key === "ArrowLeft" || key === "ArrowRight")) {
      event.preventDefault();
      const step = (key === "ArrowRight" ? 20 : -20) * (event.target.dataset.resize === "details" ? -1 : 1);
      setWidth(event.target, resizedPane(event.target).getBoundingClientRect().width + step);
      saveWidths();
      return;
    }

    if (event.target === filter) {
      if (key === "ArrowDown") {
        event.preventDefault();
        main.querySelector(".current td.link a")?.focus();
      }
      return;
    }
    if (event.target.closest?.(".details") && key !== "Escape") return;

    const links = [...main.querySelectorAll(".current td.link a")];
    const index = links.indexOf(document.activeElement);
    if (key === "/") {
      event.preventDefault();
      filter.focus();
    } else if (key === "Escape") {
      closeDetails();
    } else if (key === "ArrowDown" || key === "ArrowUp" || (view === "grid" && /^Arrow(Left|Right)$/.test(key))) {
      if (!links.length) return;
      event.preventDefault();
      // In the icon view, up and down move by a whole row.
      const top = links[0].getBoundingClientRect().top;
      const rowLength = view === "grid" ? links.filter((link) => link.getBoundingClientRect().top === top).length : 1;
      const step = { ArrowDown: rowLength, ArrowUp: -rowLength, ArrowRight: 1, ArrowLeft: -1 }[key];
      const link = links[index < 0 ? 0 : Math.max(0, Math.min(links.length - 1, index + step))];
      link.focus();
      const entry = entryFor(link);
      if (selected && entry && !entry.folder) selectEntry(entry);
    } else if (key === "ArrowRight" && index >= 0) {
      const entry = entryFor(links[index]);
      if (!entry) return;
      event.preventDefault();
      if (entry.folder) navigate(entry.url, { focus: "first" });
      else selectEntry(entry);
    } else if (key === "ArrowLeft" && path !== "/") {
      event.preventDefault();
      navigate(parentUrl(), { focus: folderUrl(segments()) });
    }
  });

  filter.addEventListener("input", renderTable);
  systemDark.addEventListener("change", labelTheme);
  window.addEventListener("popstate", () => navigate(window.location.href, { push: false }));

  // Start from the listing the server already sent.
  labelTheme();
  labelView();
  showAccount();
  const here = window.location.origin + window.location.pathname;
  current = parseListing(document, here);
  cache.set(here, { entries: current, time: Date.now() });
  render();
  const names = segments();
  if (names.length) {
    const token = navigation;
    Promise.all(names.map((_, index) => load(folderUrl(names.slice(0, index))))).then((above) => {
      if (token !== navigation) return;
      ancestors = above.map((listing) => listing ?? []);
      const entry = selected;
      const query = filter.value;
      selected = null;
      render();
      if (query) {
        filter.value = query;
        renderTable();
      }
      selectEntry(entry);
    });
  }
})();
