import { readdirSync, statSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { expect, test, type BrowserContext, type Page } from "@playwright/test";
import { textoDePdf } from "./texto-pdf";

/**
 * Humo contra producción, solo lectura: entra con cada usuario y abre TODAS las pantallas. Cada una
 * debe abrir sin errores o, si no le toca a ese rol, regresarlo al inicio. No llena formularios ni
 * escribe nada. La sesión se arma sin mandar correo: la clave secreta genera el código de acceso
 * (generateLink no envía nada) y con él se entra como la persona.
 *
 * Dos organizaciones:
 *   · XG (la real): admin_org y finanzas.
 *   · DEMO (datos sintéticos de `npm run demo`): admin_org, finanzas, equipo y comisionista. Tiene
 *     datos en cada estatus y tipo de honorario, para que una pantalla que solo truena con datos
 *     (como Catálogos con un convenio) no pase en verde por tener la lista vacía.
 *
 * La lista de pantallas sale de las rutas reales (app/**\/page.tsx): si se agrega una ruta y no
 * está en PANTALLAS, la primera prueba falla. Necesita en .env.local NEXT_PUBLIC_SUPABASE_URL,
 * NEXT_PUBLIC_SUPABASE_ANON_KEY y SUPABASE_SECRET_KEY; sin la secreta, se salta.
 */

const URL_SUPABASE = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
const ANON = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "";
const SECRETA = process.env.SUPABASE_SECRET_KEY ?? "";

type Rol = "admin_org" | "finanzas" | "admin_marca" | "equipo" | "comisionista";

const QUIENES: { org: "XG" | "DEMO"; rol: Rol; correo: string }[] = [
  { org: "XG", rol: "admin_org", correo: process.env.HUMO_ADMIN ?? "xchel@arqosuv.com" },
  { org: "XG", rol: "finanzas", correo: process.env.HUMO_FINANZAS ?? "xchel+finanzas@arqosuv.com" },
  { org: "DEMO", rol: "admin_org", correo: "xchel+demo-admin@arqosuv.com" },
  { org: "DEMO", rol: "finanzas", correo: "xchel+demo-finanzas@arqosuv.com" },
  // admin_marca: ve lo de una sola marca de DEMO (las pantallas de operación sí; las de dinero y configuración, no).
  { org: "DEMO", rol: "admin_marca", correo: "xchel+demo-marca@arqosuv.com" },
  { org: "DEMO", rol: "equipo", correo: "xchel+demo-equipo@arqosuv.com" },
  { org: "DEMO", rol: "comisionista", correo: "xchel+demo-ana@arqosuv.com" },
];

/** abre: carga y se queda ahí · inicio: la regresa a "/". */
type Espera = "abre" | "inicio";

/** Datos reales para llenar las rutas con [parámetros], vistos por quien entra. Solo se leen. */
type Datos = {
  org: string;
  codigo: string | null;
  porCotizar: string | null;
  trabajo: string | null;
  trabajoPorPagar: string | null;
  comisionista: string | null;
  alta: string | null;
  /** Slug de una tarjeta publicada de la organización (para /t/…). */
  tarjeta: string | null;
  /** El mes anterior, AAAA-MM. */
  mesCierre: string;
  /** Un cálculo de traslado propio (Mis cálculos es solo de quien calculó). */
  calculo: string | null;
};

type Pantalla = {
  /** Lo que hay que abrir; nulo si no hay datos para esa ruta (se anota y se salta). */
  rutas: (d: Datos) => (string | null)[];
  espera: Record<Rol, Espera>;
  /** Sin sesión (páginas públicas): no se prueba por rol, solo que abra. */
  publica?: boolean;
  /** Abre solo para super_plataforma (el admin_org de XG); a todos los demás los regresa al inicio. */
  soloSuperPlataforma?: boolean;
  /** Si una ruta del patrón espera otra cosa (p. ej. contrato y acta, solo admin_org en 0101). */
  esperaPorRuta?: Record<string, Record<Rol, Espera>>;
  /** Herramienta del catálogo: si no está activa para quien entra (p. ej. apagada en XG), lo regresa al inicio. */
  herramienta?: string;
};

const TODOS: Record<Rol, Espera> = { admin_org: "abre", finanzas: "abre", admin_marca: "abre", equipo: "abre", comisionista: "abre" };
/** ROLES_OPERACION: admin_org, finanzas y admin_marca (este, filtrado a sus marcas). */
const OPERACION: Record<Rol, Espera> = { admin_org: "abre", finanzas: "abre", admin_marca: "abre", equipo: "inicio", comisionista: "inicio" };
/** Staff: admin_org y finanzas (dinero, altas, reportes). */
const STAFF: Record<Rol, Espera> = { admin_org: "abre", finanzas: "abre", admin_marca: "inicio", equipo: "inicio", comisionista: "inicio" };
const SOLO_ADMIN: Record<Rol, Espera> = { admin_org: "abre", finanzas: "inicio", admin_marca: "inicio", equipo: "inicio", comisionista: "inicio" };
const SOLO_COMISIONISTA: Record<Rol, Espera> = { admin_org: "inicio", finanzas: "inicio", admin_marca: "inicio", equipo: "inicio", comisionista: "abre" };
const EQUIPO_Y_STAFF: Record<Rol, Espera> = { admin_org: "abre", finanzas: "abre", admin_marca: "abre", equipo: "abre", comisionista: "inicio" };
const COMISIONISTA_Y_STAFF: Record<Rol, Espera> = { admin_org: "abre", finanzas: "abre", admin_marca: "abre", equipo: "inicio", comisionista: "abre" };

/** Cada ruta real de la aplicación y qué le pasa a cada rol. */
const PANTALLAS: Record<string, Pantalla> = {
  "/": { rutas: () => ["/"], espera: TODOS, publica: true },
  "/admin/alertas": { rutas: () => ["/admin/alertas"], espera: OPERACION },
  "/admin/altas": { rutas: () => ["/admin/altas", "/admin/altas?ver=todas"], espera: STAFF },
  "/admin/altas/[id]": { rutas: (d) => [d.alta && `/admin/altas/${d.alta}`], espera: STAFF },
  "/admin/altas/nueva": { rutas: () => ["/admin/altas/nueva"], espera: STAFF },
  "/admin/catalogos": { rutas: () => ["/admin/catalogos"], espera: SOLO_ADMIN },
  "/admin/accesos": { rutas: () => ["/admin/accesos"], espera: SOLO_ADMIN },
  "/admin/bitacora": { rutas: () => ["/admin/bitacora"], espera: SOLO_ADMIN },
  "/admin/estadisticas": { rutas: () => ["/admin/estadisticas"], espera: STAFF },
  "/admin/paquetes": { rutas: () => ["/admin/paquetes"], espera: STAFF },
  "/paquetes": { rutas: () => ["/paquetes"], espera: SOLO_COMISIONISTA },
  "/admin/accesos/[id]": { rutas: (d) => [d.comisionista && `/admin/accesos/${d.comisionista}`], espera: SOLO_ADMIN },
  "/admin/cierres": { rutas: () => ["/admin/cierres"], espera: STAFF },
  "/admin/cierres/[mes]": { rutas: (d) => [`/admin/cierres/${d.mesCierre}`], espera: STAFF },
  "/admin/comisiones": { rutas: () => ["/admin/comisiones"], espera: STAFF },
  "/admin/comisiones/pagar": { rutas: (d) => [d.comisionista && `/admin/comisiones/pagar?c=${d.comisionista}`], espera: STAFF },
  "/admin/comisionistas": { rutas: () => ["/admin/comisionistas"], espera: OPERACION },
  "/admin/comisionistas/[id]": { rutas: (d) => [d.comisionista && `/admin/comisionistas/${d.comisionista}`], espera: OPERACION },
  "/admin/comisionistas/importar": { rutas: () => ["/admin/comisionistas/importar"], espera: SOLO_ADMIN },
  "/admin/comisionistas/nuevo": { rutas: () => ["/admin/comisionistas/nuevo"], espera: SOLO_ADMIN },
  "/admin/configuracion": { rutas: () => ["/admin/configuracion"], espera: SOLO_ADMIN },
  "/admin/equipo": { rutas: () => ["/admin/equipo"], espera: STAFF },
  "/admin/niveles": { rutas: () => ["/admin/niveles"], espera: SOLO_ADMIN },
  "/admin/pagos": { rutas: () => ["/admin/pagos"], espera: OPERACION },
  "/admin/referidos": { rutas: () => ["/admin/referidos"], espera: STAFF },
  "/admin/reportes": { rutas: (d) => ["/admin/reportes", `/admin/reportes?mes=${d.mesCierre}-01`], espera: STAFF },
  "/admin/solicitudes": { rutas: () => ["/admin/solicitudes"], espera: OPERACION },
  "/admin/solicitudes/[id]": { rutas: (d) => [d.porCotizar && `/admin/solicitudes/${d.porCotizar}`], espera: OPERACION },
  "/admin/testimonios": { rutas: () => ["/admin/testimonios"], espera: SOLO_ADMIN },
  "/admin/traer-de-notion": { rutas: () => ["/admin/traer-de-notion"], espera: SOLO_ADMIN },
  "/admin/tramites": {
    rutas: () => [
      "/admin/tramites",
      "/admin/tramites?estatus=todos&origen=liga",
      "/admin/tramites?folio=1",
      "/admin/tramites?cobro=1&todos=1",
      "/admin/tramites?estimado=1",
      "/admin/tramites?q=DEMO",
    ],
    espera: OPERACION,
  },
  "/ajustes": { rutas: () => ["/ajustes"], espera: SOLO_ADMIN },
  "/ajustes/parametros": { rutas: () => ["/ajustes/parametros"], espera: SOLO_ADMIN },
  // Calculadora de traslado (0055): activa en XG y DEMO para todos; un cálculo guardado es de quien lo hizo (no se abre aquí).
  "/calculadora": { rutas: () => ["/calculadora"], espera: TODOS },
  // Mapa catastral (0059): nace apagado; en DEMO, encendido para todos. Abrir la pantalla no consulta IDECATQ.
  "/mapa-catastral": { rutas: () => ["/mapa-catastral"], espera: TODOS, herramienta: "mapa_catastral" },
  // Agenda (0091): herramienta del catálogo; apagada salvo admin_org de XG y DEMO (admin_org y comisionistas).
  "/agenda": { rutas: () => ["/agenda"], espera: TODOS, herramienta: "agenda" },
  "/agenda/calendario": { rutas: () => ["/agenda/calendario"], espera: TODOS, herramienta: "agenda" },
  "/agenda/cita/[id]": { rutas: () => ["/agenda/cita/nueva"], espera: TODOS, herramienta: "agenda" },
  "/agenda/contactos": { rutas: () => ["/agenda/contactos"], espera: TODOS, herramienta: "agenda" },
  "/agenda/contactos/[id]": { rutas: () => ["/agenda/contactos/nuevo"], espera: TODOS, herramienta: "agenda" },
  // Portada solo con herramientas (0056): cada tarjeta abre su pantalla.
  "/panel": { rutas: () => ["/panel"], espera: { admin_org: "inicio", finanzas: "inicio", admin_marca: "inicio", equipo: "abre", comisionista: "abre" } },
  "/admin": { rutas: () => ["/admin"], espera: OPERACION },
  // Menú por secciones (dic-2026): las páginas de cada sección; las pantallas de siempre siguen en su ruta.
  "/mis-trabajos": { rutas: () => ["/mis-trabajos"], espera: SOLO_COMISIONISTA },
  "/mi-cuenta": { rutas: () => ["/mi-cuenta"], espera: SOLO_COMISIONISTA },
  "/administracion": { rutas: () => ["/administracion"], espera: OPERACION },
  "/herramientas": { rutas: () => ["/herramientas"], espera: TODOS },
  // Herramientas de asesor (0100): encendidas en DEMO para admin_org, finanzas, equipo y comisionistas (no admin_marca).
  // Contrato y acta (0101): solo admin_org mientras el interruptor de Ajustes esté apagado.
  "/herramientas/[herramienta]": { rutas: () => ["/herramientas/ficha-captacion", "/herramientas/checklist-documentos", "/herramientas/contrato-arrendamiento", "/herramientas/acta-entrega"],
    espera: { admin_org: "abre", finanzas: "abre", admin_marca: "inicio", equipo: "abre", comisionista: "abre" },
    esperaPorRuta: { "/herramientas/contrato-arrendamiento": SOLO_ADMIN, "/herramientas/acta-entrega": SOLO_ADMIN } },
  "/para-tus-clientes": { rutas: () => ["/para-tus-clientes"], espera: TODOS },
  "/invitar": { rutas: () => ["/invitar"], espera: TODOS },
  "/calculadora/mis-calculos": { rutas: () => ["/calculadora/mis-calculos"], espera: TODOS },
  "/mi-uso": { rutas: () => ["/mi-uso"], espera: SOLO_COMISIONISTA },
  "/calculadora/[id]": { rutas: (d) => [d.calculo && `/calculadora/${d.calculo}`], espera: TODOS },
  "/alta/[org]": { rutas: (d) => [`/alta/${d.org}`], espera: TODOS, publica: true },
  "/entrar": { rutas: () => ["/entrar"], espera: TODOS, publica: true },
  "/estado-de-cuenta": { rutas: () => ["/estado-de-cuenta"], espera: SOLO_COMISIONISTA },
  "/mis-tramites": { rutas: () => ["/mis-tramites", "/mis-tramites?ver=por_cobrar"], espera: EQUIPO_Y_STAFF },
  "/organizacion": { rutas: () => ["/organizacion"], espera: TODOS },
  "/perfil": { rutas: () => ["/perfil"], espera: SOLO_COMISIONISTA },
  // Solo super plataforma: el admin_org de XG (Xchel) lo es; el admin de DEMO, no.
  "/plataforma": { rutas: () => ["/plataforma"], espera: SOLO_ADMIN, soloSuperPlataforma: true },
  "/privacidad": { rutas: (d) => [`/privacidad?org=${d.org}`], espera: TODOS, publica: true },
  "/s/[org]/[codigo]": { rutas: (d) => [d.codigo && `/s/${d.org}/${d.codigo}`], espera: TODOS, publica: true },
  "/solicitudes/nueva": { rutas: () => ["/solicitudes/nueva"], espera: SOLO_COMISIONISTA },
  // Ya aceptados, se pueden volver a leer.
  "/t/[org]/[clave]": { rutas: (d) => [d.tarjeta && `/t/${d.org}/${d.tarjeta}`], espera: TODOS, publica: true },
  "/tarjeta": { rutas: () => ["/tarjeta"], espera: SOLO_COMISIONISTA },
  "/terminos": { rutas: () => ["/terminos"], espera: TODOS },
  "/trabajos/[id]": { rutas: (d) => [d.trabajo && `/trabajos/${d.trabajo}`, d.porCotizar && `/trabajos/${d.porCotizar}`], espera: TODOS },
  "/trabajos/[id]/pagar": { rutas: (d) => [d.trabajoPorPagar && `/trabajos/${d.trabajoPorPagar}/pagar`], espera: COMISIONISTA_Y_STAFF },
};

// Lo que pinta una pantalla cuando una consulta falla o la página truena.
const ERROR = /No se pudo leer|No se pudieron|Application error|server-side exception|Algo salió mal|permission denied|This page couldn.t load/i;
// Un id que no existe, para las rutas de staff que a los demás los regresan al inicio antes de buscar.
const NINGUNO = "00000000-0000-4000-8000-000000000000";

/** Las rutas reales: cada app/**\/page.tsx, como "/admin/altas/[id]". */
function rutasReales(): string[] {
  // Playwright corre desde la raíz del proyecto (donde está playwright.config.ts).
  const raiz = join(process.cwd(), "app");
  const rutas: string[] = [];
  const recorrer = (dir: string) => {
    for (const nombre of readdirSync(dir)) {
      const ruta = join(dir, nombre);
      if (statSync(ruta).isDirectory()) recorrer(ruta);
      else if (nombre === "page.tsx") {
        const r = relative(raiz, dir).split(sep).filter((s) => !/^\(.*\)$/.test(s)).join("/");
        rutas.push("/" + r);
      }
    }
  };
  recorrer(raiz);
  return rutas.sort();
}

/** Los datos para llenar las rutas, como los vería quien entra: el comisionista, lo suyo; el equipo, su liga. */
const SLUG_ORG = { XG: "xg", DEMO: "demo" } as const;

async function datosPara(correo: string, rol: Rol, orgSlug: string): Promise<Datos> {
  const db: SupabaseClient = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
  const { data: yo, error } = await db.from("personas").select("id, organizacion_activa").eq("correo", correo).single();
  if (error || !yo) throw new Error(`Datos para la prueba: no existe ${correo} (¿falta npm run demo?)`);
  const { data: laOrg } = await db.from("organizaciones").select("id").eq("slug", orgSlug).single();
  if (!laOrg) throw new Error(`Datos para la prueba: no existe la organización ${orgSlug}`);
  const org = laOrg.id as string;
  // Una consulta que falla truena la prueba: nunca se confunde con "no hay datos".
  const uno = async (consulta: PromiseLike<{ data: { id: string }[] | null; error: { message: string } | null }>) => {
    const { data, error: e } = await consulta;
    if (e) throw new Error(`Datos para la prueba: ${e.message}`);
    return data?.[0]?.id ?? null;
  };
  const solicitudes = () => {
    const q = db.from("solicitudes").select("id").eq("organizacion_id", org);
    return rol === "comisionista" ? q.eq("comisionista_id", yo.id) : rol === "equipo" ? q.eq("liga_de", yo.id) : q;
  };
  const [slug, codigoMembresia, codigoComisionista, porCotizar, trabajo, trabajoPorPagar, comisionista] = await Promise.all([
    db.from("organizaciones").select("slug").eq("id", org).single(),
    db.from("membresias").select("codigo_referido").eq("persona_id", yo.id).eq("organizacion_id", org).single(),
    db.from("comisionistas").select("codigo_referido").eq("persona_id", yo.id).eq("organizacion_id", org).maybeSingle(),
    uno(solicitudes().eq("estado", "solicitada").limit(1)),
    uno(rol === "equipo" ? solicitudes().limit(1) : solicitudes().eq("estado", "tramite").not("folio", "is", null).limit(1)),
    rol === "equipo" ? Promise.resolve(NINGUNO) : uno(solicitudes().eq("estado", "tramite").is("pagado_en", null).limit(1)),
    (async () => (await db.from("comisionistas").select("persona_id").eq("organizacion_id", org).limit(1)).data?.[0]?.persona_id ?? null)(),
  ]);
  const hoy = new Date();
  const anterior = new Date(Date.UTC(hoy.getUTCFullYear(), hoy.getUTCMonth() - 1, 1)).toISOString().slice(0, 7);
  const staff = rol === "admin_org" || rol === "finanzas";
  return {
    org: slug.data!.slug as string,
    codigo: ((codigoComisionista.data?.codigo_referido ?? codigoMembresia.data?.codigo_referido) as string | null) ?? null,
    porCotizar: staff ? porCotizar : (porCotizar ?? NINGUNO),
    trabajo,
    trabajoPorPagar,
    comisionista: comisionista ?? (staff ? null : NINGUNO),
    // solicitudes_alta está cerrada aun para la clave secreta: el staff la toma de la pantalla.
    alta: staff ? null : NINGUNO,
    tarjeta: await tarjetaPublicada(db, org),
    // Mis cálculos es privado aun para la clave secreta: se toma con la sesión de la persona (ver la prueba por rol).
    calculo: null,
    mesCierre: anterior,
  };
}

/**
 * El slug de una tarjeta publicada, buscada como la vería cualquiera: con la función pública (la tabla
 * está cerrada aun para la clave secreta).
 */
async function tarjetaPublicada(db: SupabaseClient, org: string): Promise<string | null> {
  const anon = createClient(URL_SUPABASE, ANON, { auth: { persistSession: false } });
  const [{ data: o }, { data: slugs }] = await Promise.all([
    db.from("organizaciones").select("slug").eq("id", org).single(),
    db.from("comisionistas").select("slug").eq("organizacion_id", org).limit(50),
  ]);
  for (const c of (slugs ?? []) as { slug: string }[]) {
    const { data } = await anon.rpc("datos_tarjeta", { p_org: o?.slug, p_clave: c.slug });
    if ((data as { disponible?: boolean } | null)?.disponible) return c.slug;
  }
  return null;
}

/**
 * El código de acceso, pedido directo a Supabase (no pasa por Tasa). Si la conexión con Supabase
 * falla, reintenta tras 2, 5 y 10 s; cualquier otro error falla a la primera. Las pantallas nunca
 * se reintentan: si una falla, la prueba falla.
 */
async function generarCodigo(correo: string) {
  const admin = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
  const ESPERAS = [2, 5, 10];
  let ultimo = "";
  for (let intento = 0; intento <= ESPERAS.length; intento++) {
    if (intento > 0) await new Promise((ok) => setTimeout(ok, ESPERAS[intento - 1] * 1000));
    let resultado;
    try {
      resultado = await admin.auth.admin.generateLink({ type: "magiclink", email: correo });
    } catch (e) {
      ultimo = (e as Error).message;
      continue;
    }
    const { data, error } = resultado;
    if (!error && data.properties?.email_otp) return data.properties;
    // Sin conexión, supabase-js devuelve AuthRetryableFetchError ("fetch failed"); un 5xx también es de Supabase.
    const deConexion = error && (error.name === "AuthRetryableFetchError" || /fetch failed/i.test(error.message) || (error.status ?? 0) >= 500);
    if (!deConexion) throw new Error(`No se pudo generar el código de ${correo}: ${error?.message ?? "Supabase no devolvió el código"}`);
    ultimo = error.message;
  }
  throw new Error(
    `Falla de conexión con Supabase al generar el acceso, no de Tasa (${correo}, ${ESPERAS.length + 1} intentos): ${ultimo}`
  );
}

/** La sesión en las cookies que lee @supabase/ssr (en trozos si es larga). */
/** Las sesiones que abre esta corrida: se cierran al terminar (no se acumulan en Supabase Auth). */
const SESIONES_ABIERTAS: string[] = [];
test.afterAll(async () => {
  if (!SECRETA || !SESIONES_ABIERTAS.length) return;
  const admin = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
  for (const token of SESIONES_ABIERTAS.splice(0)) await admin.auth.admin.signOut(token, "local");
});

/** Un PNG transparente de 1×1: lo que reciben los mosaicos del mapa en humo. */
const PNG_VACIO = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==", "base64");

/**
 * Humo no depende de servicios de fuera: los mosaicos de la capa de predios (que nuestra ruta pide en vivo a la
 * fuente) y los del satélite se contestan con un PNG vacío. Lo que se prueba es Tasa. La fuente se revisa aparte,
 * cuando se pide, con `npm run humo:fuente`. Las pruebas que llaman la ruta de mosaicos directo (pagina.request)
 * no pasan por aquí y siguen viendo la respuesta real de Tasa (p. ej. el 403 del comisionista).
 */
async function sinMosaicos(contexto: BrowserContext) {
  const vacio = { status: 200, contentType: "image/png", body: PNG_VACIO };
  await contexto.route("**/mapa-catastral/predios/**", (r) => r.fulfill(vacio));
  await contexto.route("https://api.mapbox.com/**", (r) => r.fulfill(vacio));
}

/**
 * Abre una página sin esperar imágenes (hasta que llega el HTML), con límite explícito. Si falla por la red de la
 * PC (net::ERR_NETWORK_*: Windows suspendió la red, cambió de red…), se reintenta UNA vez y queda anotado en el
 * reporte. Cualquier otra falla (de Tasa) no se reintenta.
 */
const LENTA_MS = 5000;

async function ir(pagina: Page, ruta: string) {
  const abrir = () => pagina.goto(ruta, { waitUntil: "domcontentloaded", timeout: 45_000 });
  try {
    return await abrir();
  } catch (e) {
    const mensaje = e instanceof Error ? e.message : String(e);
    if (!mensaje.includes("net::ERR_NETWORK_")) throw e;
    const codigo = mensaje.slice(mensaje.indexOf("net::ERR_NETWORK_")).split(" ")[0];
    test.info().annotations.push({ type: "reintento por red", description: `${ruta}: ${codigo}` });
    await pagina.waitForTimeout(3000);
    return await abrir();
  }
}

async function entrar(contexto: BrowserContext, correo: string, sitio: string): Promise<SupabaseClient> {
  await sinMosaicos(contexto);
  const liga = await generarCodigo(correo);

  const anon = createClient(URL_SUPABASE, ANON, { auth: { persistSession: false } });
  const { data, error: e2 } = await anon.auth.verifyOtp({ email: correo, token: liga.email_otp, type: "email" });
  if (e2 || !data.session) throw new Error(`No se pudo entrar como ${correo}: ${e2?.message}`);
  SESIONES_ABIERTAS.push(data.session.access_token);

  const ref = new URL(URL_SUPABASE).hostname.split(".")[0];
  const valor = "base64-" + Buffer.from(JSON.stringify(data.session)).toString("base64url");
  const TROZO = 3180;
  const trozos = valor.length <= TROZO ? [valor] : valor.match(new RegExp(`.{1,${TROZO}}`, "g"))!;
  const dominio = new URL(sitio).hostname;
  await contexto.addCookies(
    trozos.map((v, i) => ({
      name: trozos.length === 1 ? `sb-${ref}-auth-token` : `sb-${ref}-auth-token.${i}`,
      value: v,
      domain: dominio,
      path: "/",
      sameSite: "Lax" as const,
      secure: sitio.startsWith("https"),
    }))
  );
  const sesion = createClient(URL_SUPABASE, ANON, {
    auth: { persistSession: false },
    global: { headers: { Authorization: `Bearer ${data.session.access_token}`, ...(process.env.HUMO_SECRETO ? { "x-tasa-humo": process.env.HUMO_SECRETO } : {}) } },
  });
  // Límite de equipos (0076): con la clave de humo, la base anota esta sesión como de humo (no cuenta ni cierra otras).
  const { error: e3 } = await sesion.rpc("al_entrar", { p_navegador: "Servidor" });
  if (e3) throw new Error(`No se pudo anotar la sesión de humo de ${correo}: ${e3.message}`);
  return sesion;
}

/**
 * La organización activa de la persona (la que la app le muestra). Si no es la que se prueba (p. ej.
 * Xchel entró a DEMO desde Plataforma), se elige la correcta con `elegir_organizacion`, como el
 * selector, y al terminar se le regresa la que tenía.
 */
async function organizacionActiva(correo: string): Promise<string | null> {
  const db = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
  const { data } = await db.from("personas").select("organizacion_activa").eq("correo", correo).single();
  return (data?.organizacion_activa as string | null) ?? null;
}

/** Abre una ruta y devuelve el problema, o nulo si se comportó como se esperaba. */
async function revisar(pagina: Page, ruta: string, espera: Espera): Promise<string | null> {
  const inicio = Date.now();
  const r = await ir(pagina, ruta);
  const ms = Date.now() - inicio;
  // Una página lenta queda en el reporte con su tiempo (para saber dónde se va el tiempo de la prueba).
  if (ms > LENTA_MS) test.info().annotations.push({ type: "página lenta", description: `${ruta}: ${(ms / 1000).toFixed(1)} s` });
  const status = r?.status() ?? 0;
  if (status >= 400) return `${ruta}: respondió ${status}`;
  const donde = new URL(pagina.url()).pathname;
  if (donde === "/entrar" && ruta !== "/entrar") return `${ruta}: mandó a entrar (sin sesión)`;
  const cuerpo = (await pagina.locator("body").innerText()).slice(0, 4000);
  const error = cuerpo.match(ERROR);
  if (error) return `${ruta}: muestra "${error[0]}"`;
  const esperado = ruta.split("?")[0];
  if (espera === "abre") {
    if (donde !== esperado) return `${ruta}: debía abrir, terminó en ${donde}`;
    if ((await pagina.locator("h1").count()) === 0) return `${ruta}: abrió sin título`;
  } else if (donde !== "/") {
    return `${ruta}: debía regresar al inicio, se quedó en ${donde}`;
  }
  return null;
}

test.skip(!SECRETA || !URL_SUPABASE || !ANON, "Falta SUPABASE_SECRET_KEY (o la URL/anon) en .env.local");

test("humo: cada ruta real tiene su expectativa", () => {
  const reales = rutasReales();
  const faltan = reales.filter((r) => !(r in PANTALLAS));
  const sobran = Object.keys(PANTALLAS).filter((r) => !reales.includes(r));
  expect(faltan, "Rutas nuevas sin expectativa en humo/humo.spec.ts").toEqual([]);
  expect(sobran, "Rutas en la prueba que ya no existen").toEqual([]);
});

for (const org of ["XG", "DEMO"] as const) {
  test(`humo: páginas públicas sin sesión (${org})`, async ({ browser }) => {
    const datos = await datosPara(QUIENES.find((q) => q.org === org && q.rol === "admin_org")!.correo, "admin_org", SLUG_ORG[org]);
    const contexto = await browser.newContext();
    const pagina = await contexto.newPage();
    const problemas: string[] = [];
    for (const [patron, p] of Object.entries(PANTALLAS)) {
      if (!p.publica) continue;
      for (const ruta of p.rutas(datos)) {
        if (!ruta) {
          test.info().annotations.push({ type: "sin datos", description: patron });
          continue;
        }
        const problema = await revisar(pagina, ruta, "abre");
        if (problema) problemas.push(problema);
      }
    }
    await contexto.close();
    // DEMO tiene tarjetas publicadas: si no aparece ninguna, falta en npm run demo.
    if (org === "DEMO") expect(datos.tarjeta, "Tarjeta publicada en DEMO").not.toBeNull();
    expect(problemas).toEqual([]);
  });
}

for (const q of QUIENES) {
  test(`humo: ${q.org} ${q.rol}`, async ({ browser, baseURL }) => {
    test.setTimeout(240_000);
    const datos = await datosPara(q.correo, q.rol, SLUG_ORG[q.org]);
    const contexto = await browser.newContext();
    const sesion = await entrar(contexto, q.correo, baseURL!);
    const db = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
    const { data: esperada } = await db.from("organizaciones").select("id").eq("slug", SLUG_ORG[q.org]).single();
    const original = await organizacionActiva(q.correo);
    const cambiada = original !== esperada?.id;
    if (cambiada) {
      const { error } = await sesion.rpc("elegir_organizacion", { p_org: esperada?.id });
      if (error) throw new Error(`No se pudo elegir ${q.org} para ${q.correo}: ${error.message}`);
    }
    // admin_marca solo ve lo de su marca (RLS): las fichas se eligen entre lo que él ve, no con la llave de servicio.
    if (q.rol === "admin_marca") {
      const visibles = (((await sesion.from("solicitudes").select("id, estado, pagado_en").limit(200)).data ?? []) as { id: string; estado: string; pagado_en: string | null }[]);
      datos.porCotizar = visibles.find((s) => s.estado === "solicitada")?.id ?? null;
      datos.trabajo = visibles.find((s) => s.estado === "tramite")?.id ?? null;
      datos.trabajoPorPagar = visibles.find((s) => s.estado === "tramite" && !s.pagado_en)?.id ?? null;
      const { data: com } = await sesion.from("comisionistas").select("persona_id").limit(1);
      datos.comisionista = (com?.[0] as { persona_id: string } | undefined)?.persona_id ?? null;
    }
    // Su propio cálculo de traslado (RLS: solo de quien calculó; DEMO trae uno por persona).
    datos.calculo = (await sesion.from("calculos_traslado").select("id").limit(1)).data?.[0]?.id ?? null;
    const misHerramientas = (((await sesion.rpc("mis_herramientas")).data ?? []) as { clave: string }[]).map((h) => h.clave);
    const problemas: string[] = [];
    let abiertas = 0;
    // Si la prueba se va a quedar sin tiempo, se detiene ella misma y dice en qué página iba. Antes, Playwright la
    // cortaba a los 4 min pero el recorrido seguía "de fondo"; al final humo cerraba las sesiones y las páginas que le
    // faltaban salían "sin sesión", lo que confundía la causa real (la lentitud).
    const limite = Date.now() + 215_000;
    let sinTiempo = false;
    try {
      const pagina = await contexto.newPage();
      if (q.rol === "admin_org" || q.rol === "finanzas") {
        await ir(pagina, "/admin/altas?ver=todas");
        const ligas = pagina.locator('main a[href^="/admin/altas/"]:not([href="/admin/altas/nueva"])');
        datos.alta = (await ligas.count()) > 0 ? ((await ligas.first().getAttribute("href"))?.split("/").pop() ?? null) : null;
      }
      recorrido: for (const [patron, p] of Object.entries(PANTALLAS)) {
        if (p.publica) continue;
        for (const ruta of p.rutas(datos)) {
          if (!ruta) {
            test.info().annotations.push({ type: "sin datos", description: patron });
            continue;
          }
          if (Date.now() > limite) {
            sinTiempo = true;
            const lentas = test.info().annotations.filter((a) => a.type === "página lenta").map((a) => a.description);
            problemas.push(`Se acabó el tiempo antes de ${ruta} (${abiertas} páginas abiertas). Lentas: ${lentas.join("; ") || "ninguna sobre 5 s"}`);
            break recorrido;
          }
          const espera = (p.soloSuperPlataforma && q.org !== "XG") || (p.herramienta && !misHerramientas.includes(p.herramienta)) ? "inicio" : (p.esperaPorRuta?.[ruta] ?? p.espera)[q.rol];
          const problema = await revisar(pagina, ruta, espera);
          abiertas++;
          if (problema) problemas.push(problema);
        }
      }
      test.info().annotations.push({ type: "pantallas", description: `${abiertas}${sinTiempo ? " (se detuvo por tiempo)" : ""}` });

      // Mosaicos de líneas de predios (pasan por Tasa): solo el equipo con el mapa; a los demás, 403 desde el servidor.
      // Mosaico del centro de Querétaro, zoom 18. Nunca en la caché compartida: private.
      const mosaico = await pagina.request.get("/mapa-catastral/predios/18/57968/115743");
      const conLineas = ["admin_org", "finanzas", "equipo"].includes(q.rol) && misHerramientas.includes("mapa_catastral");
      if (conLineas) {
        if (![200, 204].includes(mosaico.status())) problemas.push(`mosaico de predios: respondió ${mosaico.status()} (debía 200)`);
        if (!/private/.test(mosaico.headers()["cache-control"] ?? "")) problemas.push(`mosaico de predios: Cache-Control "${mosaico.headers()["cache-control"]}" (debía ser private)`);
        const otra = await pagina.request.get("/mapa-catastral/predios/18/57968/115743");
        if (/HIT|STALE/.test(otra.headers()["x-vercel-cache"] ?? "")) problemas.push(`mosaico de predios: la CDN lo sirvió de su caché (${otra.headers()["x-vercel-cache"]})`);
        // No es un proxy abierto: cualquier parámetro del navegador, 400.
        const abierto = await pagina.request.get("/mapa-catastral/predios/18/57968/115743?width=2048");
        if (abierto.status() !== 400) problemas.push(`mosaico de predios con parámetro extra: respondió ${abierto.status()} (debía 400)`);
        test.info().annotations.push({ type: "mosaico", description: `${mosaico.status()} · ${mosaico.headers()["cache-control"]} · x-vercel-cache=${otra.headers()["x-vercel-cache"] ?? "—"} · con parámetro extra ${abierto.status()}` });
      } else if (mosaico.status() !== 403) {
        problemas.push(`mosaico de predios: respondió ${mosaico.status()} a ${q.rol} (debía 403)`);
      }
    } finally {
      // Se le deja la organización activa que tenía.
      if (cambiada && original) await sesion.rpc("elegir_organizacion", { p_org: original });
    }
    await contexto.close();
    // En DEMO hay datos para todo: una ruta sin datos es un hueco en `npm run demo`.
    if (q.org === "DEMO") {
      // Una solicitud por cotizar no tiene marca todavía: admin_marca no la ve (RLS), así que esa ruta no aplica para él.
      const noAplican = q.rol === "admin_marca" ? ["/admin/solicitudes/[id]", "/trabajos/[id]"] : [];
      expect(test.info().annotations.filter((a) => a.type === "sin datos" && !noAplican.includes(a.description ?? "")).map((a) => a.description), "Rutas sin datos en DEMO").toEqual([]);
    }
    expect(problemas).toEqual([]);
  });
}

/**
 * De extremo a extremo (XG admin_org): ficha de un predio YA GUARDADO y vigente en el Mapa catastral → botón
 * "Calculadora de traslado" → la calculadora abre con clave, municipio y valor catastral total llenos. Solo lee:
 * el predio sale de lo guardado en Tasa (no se consulta la fuente). Sin predio guardado, se anota y se salta.
 */
test("humo: mapa catastral → calculadora con los datos del predio", async ({ browser, baseURL }) => {
  test.setTimeout(120_000);
  const q = QUIENES.find((x) => x.org === "XG" && x.rol === "admin_org")!;
  const db = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
  const hace80 = new Date(Date.now() - 80 * 86_400_000).toISOString();
  const { data: guardado } = await db.from("catastro_predios").select("clave")
    .eq("demo", false).eq("expediente", "completo").not("geometria", "is", null).not("extra->valor_terreno", "is", null)
    .gt("consultado_en", hace80).order("consultado_en", { ascending: false }).limit(1).maybeSingle<{ clave: string }>();
  // HUMO_CLAVE_PREDIO: una clave guardada a mano, para cuando se quiere probar un predio en particular.
  const predio = process.env.HUMO_CLAVE_PREDIO ? { clave: process.env.HUMO_CLAVE_PREDIO } : guardado;
  const contexto = await browser.newContext();
  const sesion = await entrar(contexto, q.correo, baseURL!);
  const { data: xg } = await db.from("organizaciones").select("id").eq("slug", "xg").single();
  const original = await organizacionActiva(q.correo);
  if (original !== xg?.id) await sesion.rpc("elegir_organizacion", { p_org: xg?.id });
  try {
    const herramientas = (((await sesion.rpc("mis_herramientas")).data ?? []) as { clave: string }[]).map((h) => h.clave);
    if (!predio || !herramientas.includes("mapa_catastral") || !herramientas.includes("calculadora_traslado")) {
      test.info().annotations.push({ type: "sin datos", description: "mapa → calculadora (sin predio guardado o sin herramienta)" });
      return;
    }
    const pagina = await contexto.newPage();
    await ir(pagina, `/mapa-catastral?clave=${predio.clave}`);
    // El botón de la ficha (el menú de arriba también dice "Calculadora de traslado", sin datos).
    const liga = pagina.locator("main article").getByRole("link", { name: "Calculadora de traslado" });
    await expect(liga).toBeVisible({ timeout: 45_000 });
    const href = (await liga.getAttribute("href")) ?? "";
    test.info().annotations.push({ type: "liga del botón", description: href });
    await liga.click();
    await pagina.waitForURL(/\/calculadora\?/, { timeout: 30_000 });
    test.info().annotations.push({ type: "abrió", description: pagina.url() });
    const llenos = {
      clave: await pagina.locator('input[name="clave_catastral"]').inputValue(),
      municipio: await pagina.locator('select[name="municipio"]').inputValue(),
      valor: await pagina.locator('input[name="valor_catastral"]').inputValue(),
    };
    test.info().annotations.push({ type: "campos", description: JSON.stringify(llenos) });
    expect(llenos.clave, "clave catastral en la calculadora").toBe(predio.clave);
    expect(llenos.municipio, "municipio en la calculadora").not.toBe("");
    expect(Number(llenos.valor), "valor catastral total en la calculadora").toBeGreaterThan(0);
  } finally {
    if (original && original !== xg?.id) await sesion.rpc("elegir_organizacion", { p_org: original });
    await contexto.close();
  }
});

/**
 * El Mapa catastral como lo ve un comisionista (DEMO, Ana): abre, no pide ni recibe mosaicos de líneas de predios
 * (403), la ficha de un predio de ejemplo no trae propietario, operación, datos del condominio 1-4, datos del registro
 * ni visor oficial, sí "Cotizar avalúo", y el PDF no trae nada de eso ni el nombre de la fuente. Predios de ejemplo
 * (demo.sql): no consulta la fuente. Bajar el PDF anota un uso de PDF de Ana en DEMO (datos sintéticos).
 */
test("humo: DEMO comisionista en el Mapa catastral", async ({ browser, baseURL }) => {
  test.setTimeout(150_000);
  const q = QUIENES.find((x) => x.org === "DEMO" && x.rol === "comisionista")!;
  const db = createClient(URL_SUPABASE, SECRETA, { auth: { persistSession: false } });
  const contexto = await browser.newContext();
  const sesion = await entrar(contexto, q.correo, baseURL!);
  const { data: demo } = await db.from("organizaciones").select("id").eq("slug", "demo").single();
  const original = await organizacionActiva(q.correo);
  if (original !== demo?.id) await sesion.rpc("elegir_organizacion", { p_org: demo?.id });
  const PROHIBIDO = /Propietari|Valor de operación|Escritura|Notari|Contrato|Dato del condominio|Datos del registro|Historial de cambios|Visor oficial|IDECATQ|catastroedo|gobierno|Inmobiliaria Ejemplo/i;
  try {
    const pagina = await contexto.newPage();
    const mosaicosPedidos: string[] = [];
    pagina.on("request", (r) => { if (r.url().includes("/mapa-catastral/predios/")) mosaicosPedidos.push(r.url()); });

    await ir(pagina, "/mapa-catastral?clave=149999990000002");
    expect(new URL(pagina.url()).pathname, "abre la pantalla").toBe("/mapa-catastral");
    await expect(pagina.getByRole("heading", { name: "Clave 149999990000002" })).toBeVisible({ timeout: 45_000 });
    // Al nivel de calle (la ficha centra el predio): ahí el equipo pediría las líneas.
    await pagina.waitForTimeout(3000);
    expect(mosaicosPedidos, "la pantalla del comisionista no pide mosaicos de predios").toEqual([]);
    expect((await pagina.request.get("/mapa-catastral/predios/18/57968/115743")).status(), "la ruta de mosaicos").toBe(403);

    const ficha = await pagina.locator("main article").innerText();
    test.info().annotations.push({ type: "ficha", description: ficha.replace(/\s+/g, " ").slice(0, 400) });
    expect(ficha).not.toMatch(PROHIBIDO);
    expect(ficha).toContain("Indiviso");
    await expect(pagina.locator("main article").getByRole("link", { name: "Cotizar avalúo" })).toBeVisible();
    // DXF (0065): Ana DEMO está autorizada; se ven el botón y su saldo. No se baja: humo no gasta saldo.
    await expect(pagina.locator("main article").getByText("Descargar DXF")).toBeVisible();
    await expect(pagina.locator("main article").getByText(/^(Te quedan? \d+ DXF|DXF sin límite)$/)).toBeVisible();
    expect(await pagina.locator("main").innerText(), "nada en la pantalla nombra la fuente").not.toMatch(/IDECATQ|catastroedo|gobierno|visor/i);

    const r = await pagina.request.get("/mapa-catastral/pdf?clave=149999990000002");
    expect(r.status(), "PDF").toBe(200);
    expect(r.headers()["content-type"]).toBe("application/pdf");
    const texto = await textoDePdf(new Uint8Array(await r.body()));
    test.info().annotations.push({ type: "pdf", description: texto.replace(/\s+/g, " ").slice(0, 400) });
    expect(texto, "el PDF se leyó").toContain("149999990000002");
    expect(texto).not.toMatch(PROHIBIDO);
  } finally {
    if (original && original !== demo?.id) await sesion.rpc("elegir_organizacion", { p_org: original });
    await contexto.close();
  }
});

// La cuenta comisionista de PRUEBA de XG (0095: es_demo; no recibe trabajos ni sale en reportes). Con un predio rústico
// real ya guardado (no consulta la fuente ni gasta cupo): ficha sin datos personales ni la fuente, sin capas y 403 en todos los mosaicos.
const PRUEBA_XG = process.env.HUMO_PRUEBA_XG ?? "xchel+comisionista@arqosuv.com";
test("humo: XG PRUEBA comisionista en el Mapa catastral", async ({ browser, baseURL }) => {
  test.setTimeout(150_000);
  const contexto = await browser.newContext();
  await entrar(contexto, PRUEBA_XG, baseURL!);
  // Lo personal y la fuente. (A diferencia de DEMO, XG le abre al comisionista campos de "Datos del registro" —p. ej. el
  // área del polígono—: eso es configuración de la organización, no se vigila aquí.)
  const PROHIBIDO = /Propietari|Valor de operación|Escritura|Notari|Contrato|Dato del condominio|Historial de cambios|Visor oficial|IDECATQ|catastroedo|gobierno/i;
  try {
    const pagina = await contexto.newPage();
    const mosaicos: string[] = [];
    pagina.on("request", (r) => { if (/[/]mapa-catastral[/](predios|capas)[/]/.test(r.url())) mosaicos.push(r.url()); });
    await ir(pagina, "/mapa-catastral?clave=140211165140013");
    await expect(pagina.getByRole("heading", { name: "Clave 140211165140013" })).toBeVisible({ timeout: 45_000 });
    await pagina.waitForTimeout(3000);
    expect(mosaicos, "no pide mosaicos de ninguna capa").toEqual([]);
    await expect(pagina.locator("summary", { hasText: "Capas" }), "sin selector de capas").toHaveCount(0);
    for (const ruta of ["/mapa-catastral/predios/18/57968/115743", "/mapa-catastral/capas/ejidos/15/7255/14468", "/mapa-catastral/capas/uso_suelo/15/7255/14468"]) {
      expect((await pagina.request.get(ruta)).status(), ruta).toBe(403);
    }
    const ficha = await pagina.locator("main article").innerText();
    test.info().annotations.push({ type: "ficha", description: ficha.replaceAll("\n", " ").slice(0, 400) });
    expect(ficha).not.toMatch(PROHIBIDO);
    expect(ficha, "rústico: superficie en hectáreas").toMatch(/69[.]0976 ha/);
    expect(ficha, "rústico: unitario por hectárea").toMatch(/[/]ha/);
    expect(ficha, "superficie según cartografía, sin la del polígono duplicada").toContain("Superficie según cartografía");
    expect(ficha).not.toContain("Superficie del polígono");
    expect(ficha).not.toContain("Diferencia polígono");
    // DXF (0097): el comisionista nunca recibe construcciones (403 sin autorización; si la tiene, solo el polígono).
    const dxf = await pagina.request.get("/mapa-catastral/dxf?clave=140211165140013");
    expect([200, 403], "DXF del comisionista").toContain(dxf.status());
    expect(dxf.headers()["x-construcciones"], "sin construcciones").toBeUndefined();
    expect(await dxf.text()).not.toContain("CONST_");
    // DXF por zona (0098): nunca para comisionistas, ni en pantalla ni en la ruta.
    await expect(pagina.getByRole("region", { name: "Descarga por zona" })).toHaveCount(0);
    expect((await pagina.request.get("/mapa-catastral/zona?x0=349400&y0=2289000&x1=349600&y1=2289200")).status(), "zona").toBe(403);
  } finally {
    await contexto.close();
  }
});
