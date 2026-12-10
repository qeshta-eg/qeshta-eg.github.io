/* photo-kit.js — reusable item-photo module for the brand menu apps and dashboards.
   Usage:
     PhotoKit.init({supa:SUPA_URL, key:ANON_KEY, prefix:"qs_"});
     PhotoKit.wireViewer();                    // once per page: tap a photo to open the viewer
   Upload (dashboard):
     PhotoKit.pick() -> File|null
     PhotoKit.save(token, itemId, file)        // resizes to 900px + 240px thumb, uploads WebP
     PhotoKit.thumb(itemId) / PhotoKit.get(itemId) / PhotoKit.del(token, itemId)
   Viewer:
     PhotoKit.viewer(ids, startIndex)          // ids: item ids that have photos, in display order
   Server side (per brand prefix): photo_set(token,item,mime,b64,thumb,w,h), photo_get(item),
   photo_thumb(item), photo_ids(), photo_del(token,item). */
window.PhotoKit = (function(){
  var cfg = { supa:"", key:"", prefix:"qs_" };

  function init(c){ cfg = Object.assign({}, cfg, c || {}); }

  function rpc(fn, args){
    return fetch(cfg.supa + "/rest/v1/rpc/" + cfg.prefix + fn, {
      method:"POST",
      headers:{ "apikey":cfg.key, "Authorization":"Bearer "+cfg.key, "Content-Type":"application/json" },
      body: JSON.stringify(args || {})
    }).then(function(r){
      return r.text().then(function(t){
        if (!r.ok){
          var m = t;
          try { var j = JSON.parse(t); m = j.message || j.hint || j.error || t; } catch(_){}
          throw new Error(m);
        }
        return t ? JSON.parse(t) : null;
      });
    });
  }

  /* ---------- upload side ---------- */
  function shrink(file, max, quality){
    return new Promise(function(res, rej){
      var url = URL.createObjectURL(file);
      var img = new Image();
      img.onload = function(){
        try {
          var w = img.naturalWidth, h = img.naturalHeight;
          var sc = Math.min(1, max / Math.max(w, h));
          var cw = Math.max(1, Math.round(w * sc)), ch = Math.max(1, Math.round(h * sc));
          var cv = document.createElement("canvas");
          cv.width = cw; cv.height = ch;
          var ctx = cv.getContext("2d");
          ctx.fillStyle = "#fff"; ctx.fillRect(0, 0, cw, ch);
          ctx.drawImage(img, 0, 0, cw, ch);
          var d = cv.toDataURL("image/webp", quality);
          var mime = "image/webp";
          if (d.indexOf("data:image/webp") !== 0){ d = cv.toDataURL("image/jpeg", quality); mime = "image/jpeg"; }
          URL.revokeObjectURL(url);
          res({ mime: mime, b64: d.split(",")[1], w: cw, h: ch });
        } catch(e){ URL.revokeObjectURL(url); rej(e); }
      };
      img.onerror = function(){ URL.revokeObjectURL(url); rej(new Error("bad_image")); };
      img.src = url;
    });
  }

  function pick(){
    return new Promise(function(res){
      var i = document.createElement("input");
      i.type = "file"; i.accept = "image/*";
      i.style.position = "fixed"; i.style.left = "-9999px";
      document.body.appendChild(i);
      i.onchange = function(){
        var f = i.files && i.files[0] ? i.files[0] : null;
        setTimeout(function(){ i.remove(); }, 0);
        res(f);
      };
      i.click();
    });
  }

  function save(token, itemId, file){
    return Promise.all([shrink(file, 900, 0.72), shrink(file, 240, 0.7)]).then(function(r){
      var full = r[0], th = r[1];
      return rpc("photo_set", {
        p_token: token, p_item: itemId, p_mime: full.mime, p_b64: full.b64,
        p_thumb: th.b64, p_w: full.w, p_h: full.h
      });
    });
  }

  function dataUrl(r){ return r && r.b64 ? "data:" + (r.mime || "image/webp") + ";base64," + r.b64 : null; }
  function get(itemId){ return rpc("photo_get", { p_item: itemId }).then(dataUrl); }
  function thumb(itemId){ return rpc("photo_thumb", { p_item: itemId }).then(dataUrl); }
  function ids(){ return rpc("photo_ids", {}).then(function(x){ return x || []; }); }
  function del(token, itemId){ return rpc("photo_del", { p_token: token, p_item: itemId }); }

  /* ---------- full screen viewer ---------- */
  var CSS = "" +
    ".pk-ov{position:fixed;inset:0;z-index:9999;background:rgba(8,10,14,.94);display:flex;align-items:center;justify-content:center;touch-action:none;overscroll-behavior:contain;-webkit-tap-highlight-color:transparent}" +
    ".pk-ov[hidden]{display:none}" +
    ".pk-img{max-width:100vw;max-height:88vh;will-change:transform;transition:transform .18s ease-out;user-select:none;-webkit-user-drag:none;touch-action:none;border-radius:6px}" +
    ".pk-img.pk-move{transition:none}" +
    ".pk-x{position:absolute;top:14px;inset-inline-end:14px;width:40px;height:40px;border-radius:50%;border:0;background:rgba(255,255,255,.16);color:#fff;font-size:20px;line-height:1;cursor:pointer;display:flex;align-items:center;justify-content:center}" +
    ".pk-nav{position:absolute;top:50%;transform:translateY(-50%);width:42px;height:42px;border-radius:50%;border:0;background:rgba(255,255,255,.16);color:#fff;font-size:20px;cursor:pointer;display:flex;align-items:center;justify-content:center}" +
    ".pk-prev{inset-inline-start:12px}.pk-next{inset-inline-end:12px}" +
    ".pk-cap{position:absolute;bottom:18px;inset-inline:0;text-align:center;color:#fff;font-family:inherit;font-size:14px;font-weight:700;opacity:.92;padding:0 60px;line-height:1.6;direction:ltr}" +
    ".pk-spin{position:absolute;top:50%;left:50%;width:34px;height:34px;margin:-17px 0 0 -17px;border:3px solid rgba(255,255,255,.25);border-top-color:#fff;border-radius:50%;animation:pk-sp .8s linear infinite}" +
    "@keyframes pk-sp{to{transform:rotate(360deg)}}" +
    "img[data-ph]{cursor:zoom-in}" + ".pk-nav[hidden]{display:none!important}.pk-spin[hidden]{display:none!important}";

  function injectCss(){
    if (document.getElementById("pk-css")) return;
    var st = document.createElement("style");
    st.id = "pk-css"; st.textContent = CSS;
    document.head.appendChild(st);
  }

  var ov = null, imgEl = null, capEl = null, spinEl = null, prevB = null, nextB = null;
  var list = [], idx = 0, scale = 1, tx = 0, ty = 0, lastTap = 0, startX = 0, startY = 0, dragging = false;
  var cache = {};

  function build(){
    injectCss();
    ov = document.createElement("div"); ov.className = "pk-ov"; ov.hidden = true;
    imgEl = document.createElement("img"); imgEl.className = "pk-img"; imgEl.alt = "";
    spinEl = document.createElement("div"); spinEl.className = "pk-spin"; spinEl.hidden = true;
    capEl = document.createElement("div"); capEl.className = "pk-cap";
    var x = document.createElement("button"); x.className = "pk-x"; x.type = "button"; x.setAttribute("aria-label","إغلاق"); x.textContent = "✕";
    x.onclick = close;
    prevB = document.createElement("button"); prevB.className = "pk-nav pk-prev"; prevB.type="button"; prevB.setAttribute("aria-label","السابق"); prevB.textContent = "‹";
    nextB = document.createElement("button"); nextB.className = "pk-nav pk-next"; nextB.type="button"; nextB.setAttribute("aria-label","التالي"); nextB.textContent = "›";
    prevB.onclick = function(e){ e.stopPropagation(); go(-1); };
    nextB.onclick = function(e){ e.stopPropagation(); go(1); };
    ov.appendChild(imgEl); ov.appendChild(spinEl); ov.appendChild(capEl);
    ov.appendChild(x); ov.appendChild(prevB); ov.appendChild(nextB);
    document.body.appendChild(ov);

    ov.addEventListener("click", function(e){ if (e.target === ov) close(); });
    ov.addEventListener("touchstart", onStart, { passive:true });
    ov.addEventListener("touchmove", onMove, { passive:false });
    ov.addEventListener("touchend", onEnd, { passive:true });
    document.addEventListener("keydown", function(e){
      if (!ov || ov.hidden) return;
      if (e.key === "Escape") close();
      else if (e.key === "ArrowRight") go(-1);
      else if (e.key === "ArrowLeft") go(1);
    });
  }

  function apply(){ imgEl.style.transform = "translate(" + tx + "px," + ty + "px) scale(" + scale + ")"; }
  function reset(){ scale = 1; tx = 0; ty = 0; apply(); }

  function dist(t1, t2){ var dx = t1.clientX - t2.clientX, dy = t1.clientY - t2.clientY; return Math.sqrt(dx*dx + dy*dy); }

  function onStart(e){
    if (e.touches.length === 2){ dragging = false; startX = dist(e.touches[0], e.touches[1]); return; }
    startX = e.touches[0].clientX; startY = e.touches[0].clientY; dragging = true;
    imgEl.classList.add("pk-move");
    var now = Date.now();
    if (now - lastTap < 300 && Math.abs(scale - 1) < 0.05){
      scale = 2.5; tx = 0; ty = 0; apply(); lastTap = 0;
    } else {
      lastTap = now;
    }
  }

  function onMove(e){
    if (e.touches.length === 2){
      e.preventDefault();
      var d = dist(e.touches[0], e.touches[1]);
      if (startX > 0){ scale = Math.max(1, Math.min(5, scale * (d / startX))); startX = d; apply(); }
      return;
    }
    if (!dragging) return;
    var dx = e.touches[0].clientX - startX, dy = e.touches[0].clientY - startY;
    if (scale > 1.02){ e.preventDefault(); tx += dx; ty += dy; startX = e.touches[0].clientX; startY = e.touches[0].clientY; apply(); }
  }

  function onEnd(e){
    imgEl.classList.remove("pk-move");
    if (!dragging) return;
    dragging = false;
    var t = e.changedTouches && e.changedTouches[0];
    if (!t) return;
    var dx = t.clientX - startX, dy = t.clientY - startY;
    if (scale <= 1.02 && Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(dy) * 1.4){ go(dx > 0 ? -1 : 1); }
  }

  function go(step){
    if (!list.length) return;
    var n = idx + step;
    if (n < 0) n = list.length - 1;
    if (n >= list.length) n = 0;
    show(n);
  }

  function show(n){
    idx = n; reset();
    var id = list[idx];
    capEl.textContent = list.length > 1 ? (idx + 1) + " / " + list.length : "";
    prevB.hidden = nextB.hidden = list.length < 2;
    if (cache[id]){ imgEl.src = cache[id]; spinEl.hidden = true; return; }
    spinEl.hidden = false;
    imgEl.removeAttribute("src");
    get(id).then(function(u){
      if (!u) throw new Error("no_photo");
      cache[id] = u;
      if (list[idx] === id){ imgEl.src = u; spinEl.hidden = true; }
    }).catch(function(){
      if (list[idx] === id) spinEl.hidden = true;
    });
  }

  function viewer(idList, startIndex){
    if (!idList || !idList.length) return;
    if (!ov) build();
    list = idList.slice();
    ov.hidden = false;
    document.documentElement.style.overflow = "hidden";
    show(Math.max(0, Math.min(list.length - 1, startIndex || 0)));
  }

  function close(){
    if (!ov) return;
    ov.hidden = true;
    imgEl.removeAttribute("src");
    document.documentElement.style.overflow = "";
  }

  /* tap any img[data-ph] on the page: opens the viewer with every photo in the same block */
  function wireViewer(groupSelector){
    var sel = groupSelector || "section,.sec,.card,.grid";
    document.addEventListener("click", function(e){
      var im = e.target.closest ? e.target.closest("img[data-ph]") : null;
      if (!im) return;
      e.preventDefault();
      var box = im.closest(sel) || document.body;
      var all = [].slice.call(box.querySelectorAll("img[data-ph]"));
      var idList = all.map(function(x){ return x.getAttribute("data-ph"); });
      var at = all.indexOf(im);
      viewer(idList, at < 0 ? 0 : at);
    }, false);
  }

  return { init:init, pick:pick, save:save, get:get, thumb:thumb, ids:ids, del:del, rpc:rpc,
           viewer:viewer, close:close, wireViewer:wireViewer };
})();
