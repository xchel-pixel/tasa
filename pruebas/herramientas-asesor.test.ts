import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { ARCHIVO, cspHerramienta, prepararHerramienta, type ClaveHerramientaAsesor, type Inyeccion } from "@/lib/herramientas-asesor/preparar";
import { domicilioUsable, operacionDe, POR_LIGA } from "@/lib/herramientas-asesor/servir";

/**
 * Herramientas de asesor (0100): lo que Tasa les cambia antes de entregarlas. Sin dependencias externas, sin scripts sin
 * nonce, sin encabezado propio, con las conexiones TASA_* y el borrado a las 24 h.
 */

const original = (c: ClaveHerramientaAsesor) => readFileSync(join(import.meta.dirname, "..", "assets", "herramientas", ARCHIVO[c]), "utf8");
const base = (herramienta: ClaveHerramientaAsesor, extra: Partial<Inyeccion> = {}): Inyeccion => ({
  nonce: "NONCE123", herramienta, asesor: null, prellenar: null, catastro: false, solicitar: null, revisado: null, ...extra,
});
const CLAVES: ClaveHerramientaAsesor[] = ["ficha_captacion", "checklist_documentos", "contrato_arrendamiento", "acta_entrega"];

describe("Preparar las herramientas", () => {
  test.each(CLAVES)("%s: sin CDN ni Google Fonts; jsPDF, pdf.js y QRious desde /vendor con versión fija", (c) => {
    const html = prepararHerramienta(original(c), base(c));
    expect(html).not.toMatch(/cdnjs|cdn[.]jsdelivr|fonts[.]googleapis|fonts[.]gstatic|DM Sans/);
    expect(html).toContain('src="/vendor/jspdf-2.5.1/jspdf.umd.min.js"');
    expect(html).toContain('href="/vendor/manrope/manrope.css"');
  });
  test.each(CLAVES)("%s: todo <script> lleva el nonce; nada de window.claude ni comentarios de integración", (c) => {
    const html = prepararHerramienta(original(c), base(c));
    const scripts = html.match(/<script[^>]*>/g) ?? [];
    expect(scripts.length).toBeGreaterThan(1);
    expect(scripts.every((s) => s.includes('nonce="NONCE123"'))).toBe(true);
    expect(html).not.toMatch(/window[.]claude|INTEGRACIÓN CON TASA|Xchel/);
  });
  test("sin su encabezado (lo pone Tasa), pero con el botón Borrar datos de este equipo", () => {
    const html = prepararHerramienta(original("ficha_captacion"), base("ficha_captacion"));
    expect(html).toContain("header>div{display:none!important}");
    expect(html).toContain('id="borrar"');
  });
  test("TASA_asesor y TASA_prellenar en JSON que no puede cerrar el <script>", () => {
    const html = prepararHerramienta(original("ficha_captacion"), base("ficha_captacion", {
      asesor: { nombre: "Ana </script><script>alert(1)</script>", empresa: "", telefono: "4421234567", correo: "a@b.mx", logo: null },
      prellenar: { cat: "140100123619995" },
    }));
    expect(html).toContain("window.TASA_asesor=");
    expect(html).not.toContain("Ana </script>");
    expect(html).toContain('window.TASA_prellenar={"cat":"140100123619995"}');
  });
  test("TASA_catastro solo si la persona tiene el Mapa catastral; va a Tasa, nunca a la fuente", () => {
    expect(prepararHerramienta(original("ficha_captacion"), base("ficha_captacion"))).not.toContain("window.TASA_catastro=");
    const con = prepararHerramienta(original("ficha_captacion"), base("ficha_captacion", { catastro: true }));
    expect(con).toContain('fetch("/h/catastro?clave="');
  });
  test("borradores: se borran a las 24 h todos los mgp_* menos los datos del propio asesor", () => {
    const html = prepararHerramienta(original("acta_entrega"), base("acta_entrega"));
    expect(html).toContain("DIA=864e5");
    expect(html).toContain('n==="mgp_asesor_v1"');
  });
  test("Solicitar a MGP: solo con servicios (comisionista); abre la solicitud con el servicio", () => {
    expect(prepararHerramienta(original("checklist_documentos"), base("checklist_documentos"))).not.toContain("Solicitar a MGP");
    const html = prepararHerramienta(original("checklist_documentos"), base("checklist_documentos", { solicitar: { clg: "id-clg", regimen: "id-reg" } }));
    expect(html).toContain('"clg":"id-clg"');
    expect(html).toContain("/solicitudes/nueva?");
  });
  test("checklist: la fecha de revisión sale de Ajustes (arriba y en el PDF)", () => {
    const html = prepararHerramienta(original("checklist_documentos"), base("checklist_documentos", { revisado: "15 de enero de 2027" }));
    expect(html).toContain('const REV="15 de enero de 2027";');
    expect(html).toContain("Requisitos revisados al <b>15 de enero de 2027</b>");
    expect(html).not.toContain("27 de noviembre de 2026");
  });
  test.each(CLAVES)("%s: el aviso del PDF va a la ruta que lo registra (/h/<liga>/uso)", (c) => {
    const liga = Object.entries(POR_LIGA).find(([, v]) => v === c)![0];
    expect(prepararHerramienta(original(c), base(c))).toContain(`sendBeacon("/h/${liga}/uso"`);
  });
  test.each(CLAVES)("%s: cada <script> que entrega Tasa es JavaScript válido", (c) => {
    const html = prepararHerramienta(original(c), base(c, { acta: true, catastro: true, solicitar: { clg: "a", revision: "b" } }));
    const cuerpos = [...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)].map((m) => m[1]).filter((s) => s.trim());
    expect(cuerpos.length).toBeGreaterThan(0);
    for (const s of cuerpos) expect(() => new Function(s)).not.toThrow();
  });
  test("Solicitar a MGP en la revisión del valor catastral", () => {
    const html = prepararHerramienta(original("checklist_documentos"), base("checklist_documentos", { solicitar: { revision: "id-rv" } }));
    expect(html).toContain('"revision":"id-rv"');
    expect(html).toContain('["revision",/valor catastral|revisi[oó]n de valor/i,');
  });
  test("Leer INE: solo llena lo vacío; si ya hay otro dato, muestra lo leído con Usar este dato", () => {
    const html = prepararHerramienta(original("contrato_arrendamiento"), base("contrato_arrendamiento"));
    expect(html).not.toContain('if(r[k]){e.value=r[k];');
    expect(html).toContain("if(!e.value.trim()||igual(e.value,r[k]))");
    expect(html).toContain('u.textContent="Usar este dato"');
    expect(html).toContain(String.raw`.replace(/\p{M}/gu,"").replace(/\s+/g," ")`);
  });
  test("Solicitar a MGP también en el avalúo fiscal (hacendario)", () => {
    const html = prepararHerramienta(original("checklist_documentos"), base("checklist_documentos", { solicitar: { fiscal: "id-hac" } }));
    expect(html).toContain('"fiscal":"id-hac"');
    expect(html).toContain('["fiscal",/aval[uú]o fiscal|hacendario/i,"Avalúo hacendario"]');
  });
  test("contrato: Tesseract y el español desde Tasa, y solo al tocar Leer INE (no con la página ni al subir las fotos)", () => {
    const html = prepararHerramienta(original("contrato_arrendamiento"), base("contrato_arrendamiento"));
    expect(html).not.toMatch(/<script[^>]*tesseract/);
    expect(html).toContain("await window.TASA_tesseract();");
    expect(html).toContain('Tesseract.createWorker("spa",1,window.TASA_ocr)');
    expect(html).toContain('"/vendor/tesseract-5.1.1/tesseract.min.js"');
    expect(html).toContain('"/vendor/tesseract-spa-1.0.0/4.0.0_best_int"');
    expect(html).not.toContain("if(IMGS[p].f1&&IMGS[p].f2)leerINE(p)");
    expect(html).toContain(">Leer INE</button>");
  });
  test("contrato: aviso antes de bajar un PDF que lleva INE", () => {
    const html = prepararHerramienta(original("contrato_arrendamiento"), base("contrato_arrendamiento"));
    expect(html).toContain('closest("#dl_contrato")');
    expect(html).toContain("Este PDF lleva las fotos de la INE de las partes");
  });
  test("contrato → acta: solo si tiene el acta; por sessionStorage, sin INE ni identificaciones", () => {
    expect(prepararHerramienta(original("contrato_arrendamiento"), base("contrato_arrendamiento"))).not.toContain("tasa_hacer_acta");
    const html = prepararHerramienta(original("contrato_arrendamiento"), base("contrato_arrendamiento", { acta: true }));
    expect(html).toContain('sessionStorage.setItem("tasa_contrato_acta"');
    const pasa = html.slice(html.indexOf("var d={"), html.indexOf("};", html.indexOf("var d={")));
    expect(pasa).toContain("ac_dom:s.in_dom");
    expect(pasa).not.toMatch(/curp|clave|cic|rfc|clabe|_f1|_f2/);
    const acta = prepararHerramienta(original("acta_entrega"), base("acta_entrega"));
    expect(acta).toContain('sessionStorage.removeItem("tasa_contrato_acta")');
  });
  test("dirección del trabajo: si trae la descripción (de Notion), no se manda a las herramientas", () => {
    const desc = "Opinión de Valor con visita · Depto. Paseo Constituyentes 1085 int. 2 · 82.12 m² privativos · indiviso 2.7778%";
    expect(domicilioUsable(desc, desc)).toBe("");
    expect(domicilioUsable("Depto. Paseo Constituyentes 1085, 82.12 m²")).toBe("");
    expect(domicilioUsable("Avalúo hacendario para traslado de dominio. Depto. Truchuelo 1004-A")).toBe("");
    expect(domicilioUsable("Calle Moctezuma Mza. 10 Lt. 9, Loc. El Salitre, Querétaro", "Casa habitación")).toBe("Calle Moctezuma Mza. 10 Lt. 9, Loc. El Salitre, Querétaro");
    expect(domicilioUsable("Av. Constituyentes 120 int. 2")).toBe("Av. Constituyentes 120 int. 2");
    expect(domicilioUsable(null)).toBe("");
  });
  test("tipo de operación del trabajo: solo cuando se sabe", () => {
    expect(operacionDe({ calculo_traslado_id: null, servicios: { nombre_notion: "Justipreciación de Rentas" } })).toBe("arrendamiento");
    expect(operacionDe({ calculo_traslado_id: "x", servicios: { nombre_notion: "Avalúo Comercial" } })).toBe("compraventa");
    expect(operacionDe({ calculo_traslado_id: null, servicios: { nombre_notion: "Avalúo Comercial" } })).toBeNull();
  });
  test("si una versión nueva cambia lo que se espera, falla claro (no sirve a medias)", () => {
    expect(() => prepararHerramienta("<html><head></head><body></body></html>", base("ficha_captacion"))).toThrow(/Herramienta/);
  });
  test("CSP: scripts solo con nonce (sin unsafe-inline), nada sale a otro sitio, solo dentro de Tasa", () => {
    const csp = cspHerramienta("N");
    expect(csp).toContain("script-src 'self' 'nonce-N' 'wasm-unsafe-eval'");
    expect(csp).not.toMatch(/script-src[^;]*unsafe-inline/);
    expect(csp).toContain("connect-src 'self'");
    expect(csp).toContain("frame-ancestors 'self'");
  });
});
