/**
 * Las herramientas de asesor de Alex (MGP), v3: un HTML cada una (assets/herramientas). Tasa las entrega solo con sesión,
 * por su ruta (/h/[herramienta]), y antes de entregarlas les hace estos cambios. Cada uno revisa que el original traiga
 * lo que espera: si una versión nueva de Alex cambia algo, la ruta falla con un error claro en vez de servir a medias.
 *
 *  1. Dependencias servidas desde Tasa con versión fija (public/vendor), sin CDN; la letra de Tasa (Manrope).
 *  2. Cada <script> con el nonce de la petición (la CSP de la ruta solo deja correr esos).
 *  3. Sin su encabezado propio (va dentro de Tasa); queda solo el botón "Borrar datos de este equipo".
 *  4. Antes de su script: TASA_asesor, TASA_prellenar y TASA_catastro (si la persona tiene el Mapa catastral); el
 *     borrado a las 24 h de sus borradores (mgp_*, menos mgp_asesor_v1); el registro del PDF; la altura para el marco;
 *     y el botón "Solicitar a MGP" en los consejos (solo comisionistas).
 *  5. Checklist: la fecha de revisión de requisitos sale de Ajustes.
 */

export type ClaveHerramientaAsesor = "ficha_captacion" | "checklist_documentos" | "contrato_arrendamiento" | "acta_entrega";

export const ARCHIVO: Record<ClaveHerramientaAsesor, string> = {
  ficha_captacion: "ficha-captacion.html",
  checklist_documentos: "checklist-documentos.html",
  contrato_arrendamiento: "contrato-arrendamiento.html",
  acta_entrega: "acta-entrega-recepcion.html",
};

/** Los servicios del botón "Solicitar a MGP" (su id en el catálogo de la organización). */
export type ServiciosMgp = Partial<Record<"clg" | "renta" | "regimen" | "revision" | "fiscal" | "ov", string>>;

export type Inyeccion = {
  nonce: string;
  herramienta: ClaveHerramientaAsesor;
  asesor: { nombre: string; empresa: string; telefono: string; correo: string; logo: null } | null;
  prellenar: Record<string, string> | null;
  catastro: boolean;
  /** Nulo: sin botón (no es comisionista). */
  solicitar: ServiciosMgp | null;
  /** "27 de noviembre de 2026" (checklist). */
  revisado: string | null;
  /** Contrato: la persona también tiene el acta (botón "Hacer acta de entrega con estos datos"). */
  acta?: boolean;
};

/** Tesseract (lectura de INE del contrato), servido desde Tasa: se baja solo al tocar "Leer INE". */
const OCR = {
  script: "/vendor/tesseract-5.1.1/tesseract.min.js",
  worker: "/vendor/tesseract-5.1.1/worker.min.js",
  core: "/vendor/tesseract-core-5.1.1",
  lang: "/vendor/tesseract-spa-1.0.0/4.0.0_best_int",
};

const VENDOR: [string, string][] = [
  ["https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js", "/vendor/jspdf-2.5.1/jspdf.umd.min.js"],
  ["https://cdnjs.cloudflare.com/ajax/libs/qrious/4.0.2/qrious.min.js", "/vendor/qrious-4.0.2/qrious.min.js"],
  ["https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js", "/vendor/pdfjs-3.11.174/pdf.min.js"],
  ["https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js", "/vendor/pdfjs-3.11.174/pdf.worker.min.js"],
];

const FUENTES_GOOGLE = [
  '<link rel="preconnect" href="https://fonts.googleapis.com">',
  '<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>',
  '<link href="https://fonts.googleapis.com/css2?family=DM+Sans:wght@400;500;600;700&display=swap" rel="stylesheet">',
];

/** Sin su encabezado (lo pone Tasa); el botón de borrar se queda, con los colores de Tasa. */
const CSS_TASA = `<style>
body{font-family:Manrope,system-ui,sans-serif!important}
header{background:none!important;color:inherit!important;padding:10px 16px 0!important;justify-content:flex-end!important;box-shadow:none!important;border:0!important}
header>div{display:none!important}
.borrar{color:#04386c!important;border-color:#d5dbe3!important;background:#fff!important}
.borrar.conf{background:#b3261e!important;border-color:#b3261e!important;color:#fff!important}
.tasa-aviso{margin-top:12px;border:1px solid #F0D9A8;background:#FFF8EA;color:#4A3400;border-radius:10px;padding:12px 14px;font-size:14px;line-height:1.45}
.tasa-aviso div{margin-top:10px;display:flex;gap:8px;flex-wrap:wrap}
.tasa-acta{margin-top:14px;border-top:1px solid #d5dbe3;padding-top:14px}
.tasa-acta p{margin:6px 0 0;font-size:13px;color:#5E6B7D}
.tasa-leido{margin-top:6px;font-size:13px;color:#4A3400;background:#FFF8EA;border:1px solid #F0D9A8;border-radius:8px;padding:6px 10px;display:flex;flex-wrap:wrap;align-items:center;gap:6px}
.tasa-leido .btn{padding:4px 10px;font-size:13px}
.tasa-nota{margin:0 0 12px;border:1px solid #CFE3D6;background:#EEF8F1;color:#1F4D33;border-radius:10px;padding:10px 14px;font-size:14px}
.tasa-mgp{display:inline-block;margin:6px 0 0 8px;font:inherit;font-size:13px;font-weight:700;color:#fff;background:#04386c;border:0;border-radius:8px;padding:6px 10px;cursor:pointer}
</style>`;

/** JSON seguro dentro de un <script>: sin "<" que pueda cerrar la etiqueta. */
const json = (v: unknown) => JSON.stringify(v).replaceAll("<", "\\u003c");

/** El código que va antes del script de la herramienta. Corre en el navegador; no toca nada fuera de su página. */
function conexiones(i: Inyeccion): string {
  return `
(function(){
  var CLAVE=${json(i.herramienta)};
  ${i.asesor ? `window.TASA_asesor=${json(i.asesor)};` : ""}
  ${i.prellenar ? `window.TASA_prellenar=${json(i.prellenar)};` : ""}
  ${i.catastro ? `window.TASA_catastro=function(clave){return fetch("/h/catastro?clave="+encodeURIComponent(clave),{credentials:"same-origin"}).then(function(r){return r.ok?r.json():null}).catch(function(){return null})};` : ""}
  // Borradores: a las 24 h se borran solos (todos los mgp_*, menos los datos del propio asesor).
  var DIA=864e5,SELLO="tasa_sello_";
  try{
    for(var k=localStorage.length-1;k>=0;k--){var n=localStorage.key(k);
      if(!n||n.indexOf("mgp_")!==0||n==="mgp_asesor_v1")continue;
      var s=Number(localStorage.getItem(SELLO+n)||0);
      if(!s||Date.now()-s>DIA){localStorage.removeItem(n);localStorage.removeItem(SELLO+n);}}
    var poner=Storage.prototype.setItem,quitar=Storage.prototype.removeItem;
    Storage.prototype.setItem=function(n,v){poner.call(this,n,v);if(this===localStorage&&String(n).indexOf("mgp_")===0&&n!=="mgp_asesor_v1"&&!localStorage.getItem(SELLO+n))poner.call(this,SELLO+n,String(Date.now()));};
    Storage.prototype.removeItem=function(n){quitar.call(this,n);if(this===localStorage&&String(n).indexOf("mgp_")===0)quitar.call(this,SELLO+n);};
  }catch(e){}
  // El PDF bajado queda en el uso de la persona (solo que lo bajó; nada del contenido). Va a la liga (ficha-captacion), no a la clave.
  var clic=HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click=function(){try{if(this.download&&/[.]pdf$/i.test(this.download))navigator.sendBeacon(${json(`/h/${i.herramienta.replaceAll("_", "-")}/uso`)},new Blob(["pdf"],{type:"text/plain"}));}catch(e){}return clic.call(this);};
  // La altura, para que el marco de Tasa no tenga barra propia.
  function altura(){try{parent.postMessage({tasaAltura:document.documentElement.scrollHeight,herramienta:CLAVE},location.origin);}catch(e){}}
  addEventListener("load",altura);
  try{new ResizeObserver(altura).observe(document.documentElement);}catch(e){}
  ${i.solicitar ? botonMgp(i.solicitar) : ""}
  ${i.herramienta === "contrato_arrendamiento" ? contrato(i) : ""}
  ${i.herramienta === "acta_entrega" ? actaDesdeContrato() : ""}
})();`;
}

/**
 * Contrato: Tesseract se baja de Tasa solo al tocar "Leer INE"; aviso antes de bajar un PDF que lleva INE; y el paso de
 * datos al acta, en el navegador (sessionStorage de esta pestaña), sin pasar por el servidor.
 */
function contrato(i: Inyeccion): string {
  return `
  window.TASA_ocr={workerPath:location.origin+${json(OCR.worker)},corePath:location.origin+${json(OCR.core)},langPath:location.origin+${json(OCR.lang)},workerBlobURL:false};
  var cargando=null;
  window.TASA_tesseract=function(){
    if(window.Tesseract)return Promise.resolve();
    if(!cargando)cargando=new Promise(function(ok,mal){var s=document.createElement("script");s.src=${json(OCR.script)};s.nonce=${json(i.nonce)};
      s.onload=function(){ok();};s.onerror=function(){cargando=null;mal(new Error("Worker no disponible"));};document.head.appendChild(s);});
    return cargando;};
  // Aviso: el PDF del contrato lleva las fotos de la INE (Anexo B).
  var avisado=false;
  document.addEventListener("click",function(e){
    var b=e.target&&e.target.closest&&e.target.closest("#dl_contrato");
    if(!b||avisado||!document.querySelector(".thumbs img"))return;
    e.preventDefault();e.stopImmediatePropagation();
    if(document.getElementById("tasa_aviso_ine"))return;
    var a=document.createElement("div");a.id="tasa_aviso_ine";a.className="tasa-aviso";
    a.innerHTML="<b>Este PDF lleva las fotos de la INE de las partes</b> (Anexo B). Guárdalo en un lugar seguro y compártelo solo con quienes firman: no lo mandes a grupos ni lo dejes en equipos ajenos.<div><button type=\\"button\\" class=\\"btn\\" data-tasa=\\"si\\">Descargar con INE</button><button type=\\"button\\" class=\\"btn sec\\" data-tasa=\\"no\\">Cancelar</button></div>";
    a.addEventListener("click",function(ev){var q=ev.target&&ev.target.getAttribute&&ev.target.getAttribute("data-tasa");if(!q)return;
      a.remove();if(q==="si"){avisado=true;try{b.click();}finally{avisado=false;}}});
    var st=document.getElementById("dl_status");if(st)st.parentNode.insertBefore(a,st);else b.parentNode.appendChild(a);
    a.scrollIntoView({block:"nearest"});
  },true);
  ${i.acta ? `
  // Contrato → acta: inmueble, partes, fecha de firma y depósito. Nada de INE, CURP, RFC ni CLABE.
  addEventListener("load",function(){
    var st=document.getElementById("dl_status");if(!st)return;
    var c=document.createElement("div");c.className="tasa-acta";
    c.innerHTML="<button type=\\"button\\" class=\\"btn sec\\" id=\\"tasa_hacer_acta\\">Hacer acta de entrega con estos datos</button><p>Pasa al acta el inmueble, las partes, la fecha del contrato y el depósito. No pasa la INE ni datos de identificación, y no se guarda en el servidor.</p>";
    st.parentNode.insertBefore(c,st.nextSibling);
    document.getElementById("tasa_hacer_acta").addEventListener("click",function(){
      var s=typeof S==="function"?S():{};
      var nom=function(p){return (s[p+"_tipo"]==="moral"?s[p+"_razon"]:s[p+"_nombre"])||"";};
      var dep=Number(s.co_renta||0)*Number(s.co_dep||0);
      var d={ac_tipo:s.in_tipo,ac_mun:s.in_mun,ac_dom:s.in_dom,ac_cat:s.in_cat,ac_fcon:s.fi_fecha,ac_arr:nom("ar"),ac_art:nom("at"),dep:dep>0?String(Math.round(dep*100)/100):""};
      Object.keys(d).forEach(function(k){if(!d[k])delete d[k];});
      try{sessionStorage.setItem("tasa_contrato_acta",JSON.stringify(d));}catch(e){}
      top.location.href="/herramientas/acta-entrega";
    });
  });` : ""}`;
}

/** Acta: si viene del contrato (misma pestaña), toma esos datos una sola vez y los borra. */
function actaDesdeContrato(): string {
  return `
  try{var de=sessionStorage.getItem("tasa_contrato_acta");
    if(de){sessionStorage.removeItem("tasa_contrato_acta");window.TASA_prellenar=Object.assign({},window.TASA_prellenar||{},JSON.parse(de));
      addEventListener("DOMContentLoaded",function(){var w=document.querySelector(".wrap");if(!w)return;var n=document.createElement("p");n.className="tasa-nota";
        n.textContent="Llenamos el inmueble, las partes, la fecha del contrato y el depósito con los datos del contrato. Revísalos.";w.insertBefore(n,w.firstChild);});}
  }catch(e){}`;
}

/** "Solicitar a MGP" junto a cada consejo que dice que MGP lo hace; abre la solicitud con el servicio ya elegido. */
function botonMgp(s: ServiciosMgp): string {
  return `
  var SERV=${json(s)};
  var TEMAS=[["clg",/libertad de gravamen/i,"Certificado de libertad de gravamen"],["renta",/justipreciaci/i,"Justipreciación de rentas"],
    ["regimen",/r[eé]gimen en condominio/i,"Régimen en condominio"],["revision",/valor catastral|revisi[oó]n de valor/i,"Revisión del valor catastral"],["fiscal",/aval[uú]o fiscal|hacendario/i,"Avalúo hacendario"],["ov",/opini[oó]n de valor|aval[uú]o MGP/i,"Opinión de valor"]];
  function campo(k){var e=document.querySelector('[data-k="'+k+'"]');return e&&e.value?String(e.value).trim():"";}
  function marcar(){
    document.querySelectorAll("li, .t, .tip, .note").forEach(function(el){
      if(el.querySelector(".tasa-mgp")||el.closest(".tasa-mgp-hecho"))return;
      var txt=el.textContent||"";if(txt.indexOf("MGP")<0)return;
      for(var t=0;t<TEMAS.length;t++){var tema=TEMAS[t];if(!SERV[tema[0]]||!tema[1].test(txt))continue;
        var b=document.createElement("button");b.type="button";b.className="tasa-mgp";b.textContent="Solicitar a MGP";
        b.addEventListener("click",function(id,nombre){return function(){
          var clave=campo("cat")||campo("in_cat")||campo("ac_cat");
          var q=new URLSearchParams({desde:"herramienta",servicio_id:id,nota:"Solicito a MGP: "+nombre+(clave?" (clave "+clave+")":"")});
          if(/^[0-9]{15}$/.test(clave))q.set("clave",clave);
          top.location.href="/solicitudes/nueva?"+q.toString();};}(SERV[tema[0]],tema[2]));
        el.classList.add("tasa-mgp-hecho");el.appendChild(b);break;}
    });
  }
  addEventListener("load",function(){marcar();new MutationObserver(marcar).observe(document.body,{childList:true,subtree:true});});`;
}

/**
 * Leer INE: solo llena lo vacío (o lo que ya dice lo mismo). Si el campo trae otro dato, no lo toca: muestra lo leído abajo,
 * con "Usar este dato". Sin plantillas de texto (`): va tal cual dentro del script del contrato.
 */
const LECTURA_INE = String.raw`    const r=parseINE(t1,t2),ok=[],no=[],dif=[];
    const igual=(a,b)=>{const n=v=>String(v).normalize("NFD").replace(/\p{M}/gu,"").replace(/\s+/g," ").trim().toUpperCase();return n(a)===n(b);};
    CAMPOS.forEach(([k,l])=>{const e=$('[data-k="'+p+'_'+k+'"]');const vieja=e.parentElement.querySelector(".tasa-leido");if(vieja)vieja.remove();
      if(!r[k]){if(!e.value)no.push(l);return;}
      if(!e.value.trim()||igual(e.value,r[k])){e.value=r[k];e.style.background="#EEF8F1";ok.push(l);if(e.dataset.fmt)fmtCheck(e);return;}
      dif.push(l);const d=document.createElement("div");d.className="tasa-leido";d.append("Leído de la INE: ");const b=document.createElement("b");b.textContent=r[k];d.append(b);
      const u=document.createElement("button");u.type="button";u.className="btn sec";u.textContent="Usar este dato";
      u.addEventListener("click",()=>{e.value=r[k];e.style.background="#EEF8F1";if(e.dataset.fmt)fmtCheck(e);d.remove();sync();save();});d.append(u);e.parentElement.appendChild(d);});
    no.push("domicilio");sync();save();
    st.className="status "+(ok.length||dif.length?"ok":"err");
    st.innerHTML=(ok.length?"✓ Leídos completos y verificados: <b>"+ok.join(", ")+"</b> (en verde).<br>":dif.length?"":"No se pudo leer ningún dato completo. ")+
      (dif.length?"Ya tenían otro dato y no se cambiaron: <b>"+dif.join(", ")+"</b>. Abajo de cada uno está lo leído, con «Usar este dato».<br>":"")+
      "<span style=\"color:var(--err)\">Captura a mano viendo la imagen: "+no.join(", ")+".</span>";`;

/** Cambia el tramo que va de `inicio` a `fin` (incluidos); falla claro si no está. */
function reemplazarTramo(html: string, inicio: string, fin: string, nuevo: string, que: string): string {
  const a = html.indexOf(inicio);
  const b = a < 0 ? -1 : html.indexOf(fin, a);
  if (a < 0 || b < 0 || html.indexOf(inicio, a + 1) >= 0) throw new Error(`Herramienta: no se encontró ${que}`);
  return html.slice(0, a) + nuevo + html.slice(b + fin.length);
}

function reemplazar(html: string, buscado: string, nuevo: string, que: string): string {
  if (!html.includes(buscado)) throw new Error(`Herramienta: no se encontró ${que}`);
  return html.split(buscado).join(nuevo);
}

export function prepararHerramienta(original: string, i: Inyeccion): string {
  let html = original.split("\r\n").join("\n");
  // La letra de Google (DM Sans) se quita: va la de Tasa, servida desde Tasa.
  if (!html.includes(FUENTES_GOOGLE[2])) throw new Error("Herramienta: no se encontró la letra de Google");
  html = html.split("\n").filter((l) => !/<link[^>]*fonts[.]g(oogleapis|static)[.]com/.test(l)).join("\n");
  for (const [cdn, local] of VENDOR) if (html.includes(cdn)) html = html.split(cdn).join(local);
  if (i.herramienta === "contrato_arrendamiento") {
    // Tesseract ya no se carga con la página: se baja de Tasa al tocar "Leer INE" (y no al subir las fotos).
    html = reemplazar(html, '<script src="https://cdn.jsdelivr.net/npm/tesseract.js@5/dist/tesseract.min.js"></script>\n', "", "Tesseract");
    html = reemplazar(html, 'if(!window.Tesseract)throw new Error("Worker no disponible");', "await window.TASA_tesseract();", "la carga de Tesseract");
    html = reemplazar(html, '{langPath:"https://cdn.jsdelivr.net/npm/@tesseract.js-data/spa/4.0.0_best_int"}', "window.TASA_ocr", "los datos de español");
    html = reemplazar(html, "if(IMGS[p].f1&&IMGS[p].f2)leerINE(p);else{",
      'if(IMGS[p].f1&&IMGS[p].f2){const st=$("#"+p+"_st");st.className="status";st.textContent="Listas para el Anexo B. Toca «Leer INE» para llenar los datos.";}else{',
      "la lectura al subir las fotos");
    html = reemplazar(html, ">Volver a intentar lectura</button>", ">Leer INE</button>", "el botón de lectura");
    html = reemplazarTramo(html, "    const r=parseINE(t1,t2),ok=[],no=[];", 'Captura a mano viendo la imagen: ${no.join(", ")}.</span>`;', LECTURA_INE, "la lectura de la INE");
  }
  if (/https:[/][/](cdnjs|cdn[.]jsdelivr|unpkg|fonts[.]g)/.test(html.replace(/https:[/][/]wa[.]me/g, ""))) {
    throw new Error("Herramienta: quedó una dependencia externa");
  }
  html = html.split('"DM Sans"').join("Manrope");
  if (i.herramienta === "checklist_documentos" && i.revisado) {
    html = reemplazar(html, 'const REV="27 de noviembre de 2026";', `const REV=${json(i.revisado)};`, "la fecha del checklist");
    html = reemplazar(html, "Requisitos revisados al <b>27 de noviembre de 2026</b>", `Requisitos revisados al <b>${i.revisado}</b>`, "el aviso de la fecha");
  }
  // Sin ningún script ajeno: solo los suyos (con nonce) y el de Tasa.
  html = html.replace(/<script(?=[ >])/g, `<script nonce="${i.nonce}"`);
  html = reemplazar(html, "</head>", `<link rel="stylesheet" href="/vendor/manrope/manrope.css">\n${CSS_TASA}\n<script nonce="${i.nonce}">${conexiones(i)}</script>\n</head>`, "el </head>");
  return html;
}

/** La CSP de la ruta: solo lo de Tasa, scripts con el nonce, nada que salga a otro sitio. */
export function cspHerramienta(nonce: string): string {
  return [
    "default-src 'self'",
    `script-src 'self' 'nonce-${nonce}' 'wasm-unsafe-eval'`,
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob:",
    "font-src 'self'",
    "connect-src 'self'",
    "worker-src 'self' blob:",
    "frame-ancestors 'self'",
    "base-uri 'none'",
    "object-src 'none'",
    "form-action 'self'",
  ].join("; ");
}
