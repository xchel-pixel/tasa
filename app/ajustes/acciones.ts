"use server";

import { revalidatePath } from "next/cache";
import { exigirRol } from "@/lib/sesion";
import { crearClienteServidor } from "@/lib/supabase/server";

export type EstadoAjustes = { mensaje: string | null; error: string | null };

export async function guardarAjustes(
  _previo: EstadoAjustes,
  formData: FormData
): Promise<EstadoAjustes> {
  const persona = await exigirRol("admin_org");

  const contacto = String(formData.get("contacto_soporte") ?? "").trim();
  const dia = Number(formData.get("dia_limite_pago_comision"));
  const terminos = String(formData.get("terminos") ?? "").trim();
  const aviso = String(formData.get("aviso_privacidad") ?? "").trim();
  const bienvenida = String(formData.get("correo_bienvenida") ?? "").trim();
  const rechazo = String(formData.get("correo_rechazo") ?? "").trim();
  const vigencia = Number(formData.get("referido_vigencia_meses"));
  const porTelefono = Number(formData.get("liga_max_por_telefono"));
  const porConexion = Number(formData.get("liga_max_por_conexion"));
  const notaTarjeta = String(formData.get("nota_tarjeta") ?? "").trim();
  const notaLiga = String(formData.get("nota_liga") ?? "").trim();
  const notaPdf = String(formData.get("nota_pdf") ?? "").trim();
  const textoInvitar = String(formData.get("texto_invitar") ?? "").trim();
  const textoClientes = String(formData.get("texto_clientes") ?? "").trim();
  if (!textoInvitar.includes("{liga}") || !textoClientes.includes("{liga}") || textoInvitar.length > 500 || textoClientes.length > 500) {
    return { mensaje: null, error: "Los mensajes de WhatsApp deben llevar {liga} y van hasta 500 caracteres." };
  }
  if (!notaTarjeta || !notaLiga || !notaPdf || notaTarjeta.length > 600 || notaLiga.length > 2000 || notaPdf.length > 160) {
    return { mensaje: null, error: "La nota de independencia no puede quedar vacía (tarjeta hasta 600, liga hasta 2,000 y PDF hasta 160 caracteres)." };
  }
  if (terminos.length > 20000 || aviso.length > 20000) {
    return { mensaje: null, error: "Los textos van hasta 20,000 caracteres." };
  }
  if (!bienvenida || !rechazo || bienvenida.length > 5000 || rechazo.length > 2000) {
    return { mensaje: null, error: "Los correos de bienvenida y rechazo no pueden quedar vacíos (hasta 5,000 y 2,000 caracteres)." };
  }
  if (contacto.length > 120) {
    return { mensaje: null, error: "Máximo 120 caracteres." };
  }
  if (!Number.isInteger(dia) || dia < 1 || dia > 28) {
    return { mensaje: null, error: "El día límite va del 1 al 28." };
  }
  if (!Number.isInteger(porTelefono) || porTelefono < 1 || porTelefono > 100 || !Number.isInteger(porConexion) || porConexion < 1 || porConexion > 500) {
    return { mensaje: null, error: "Los límites de la liga de clientes van de 1 a 100 por teléfono y de 1 a 500 por conexión." };
  }
  if (!Number.isInteger(vigencia) || vigencia < 1 || vigencia > 120) {
    return { mensaje: null, error: "La vigencia del bono de referidos va de 1 a 120 meses." };
  }

  const supabase = await crearClienteServidor();
  const { error, count } = await supabase
    .from("ajustes")
    .update(
      {
        contacto_soporte: contacto || null,
        dia_limite_pago_comision: dia,
        terminos: terminos || null,
        aviso_privacidad: aviso || null,
        correo_bienvenida: bienvenida,
        correo_rechazo: rechazo,
        bono_referido_equipo: formData.get("bono_referido_equipo") === "on",
        referido_vigencia_meses: vigencia,
        liga_max_por_telefono: porTelefono,
        liga_max_por_conexion: porConexion,
        nota_tarjeta: notaTarjeta,
        nota_liga: notaLiga,
        nota_pdf: notaPdf,
        texto_invitar: textoInvitar,
        texto_clientes: textoClientes,
        finanzas_asigna: formData.get("finanzas_asigna") === "on",
        actualizado_en: new Date().toISOString(),
      },
      { count: "exact" }
    )
    .eq("organizacion_id", persona.organizacion.id);

  // Un update que el RLS no deja pasar no truena: toca cero filas.
  if (error || count !== 1) {
    return { mensaje: null, error: "No se pudo guardar. Inténtalo otra vez." };
  }

  revalidatePath("/ajustes");
  revalidatePath("/");
  return {
    mensaje: contacto ? "Guardado." : "Guardado. No se mostrará contacto.",
    error: null,
  };
}

/** El prefijo con el que Tasa genera folios (conector manual). Aplica a los siguientes. */
export async function guardarPrefijo(_previo: EstadoAjustes, formData: FormData): Promise<EstadoAjustes> {
  const persona = await exigirRol("admin_org");
  const prefijo = String(formData.get("prefijo_folio") ?? "").trim().toUpperCase();
  if (!/^[A-Z0-9]{2,6}$/.test(prefijo)) return { mensaje: null, error: "De 2 a 6 letras o números." };
  const supabase = await crearClienteServidor();
  const { error, count } = await supabase
    .from("organizaciones")
    .update({ prefijo_folio: prefijo }, { count: "exact" })
    .eq("id", persona.organizacion.id);
  if (error || count !== 1) return { mensaje: null, error: "No se pudo guardar. Inténtalo otra vez." };
  revalidatePath("/ajustes");
  return { mensaje: `Guardado: los siguientes folios serán ${prefijo}-AAAA-NNNN.`, error: null };
}

/** Límite de equipos a la vez por rol (0076). Vacío = sin límite; admin_org siempre sin límite. Queda en la bitácora. */
export async function guardarLimiteEquipos(_previo: EstadoAjustes, formData: FormData): Promise<EstadoAjustes> {
  await exigirRol("admin_org");
  const limites: Record<string, number | null> = {};
  for (const rol of ["comisionista", "equipo", "finanzas", "admin_marca"]) {
    const v = String(formData.get(rol) ?? "").trim();
    const n = Number(v);
    if (v && (!Number.isInteger(n) || n < 1 || n > 20)) return { mensaje: null, error: "Cada máximo va de 1 a 20, o vacío para sin límite." };
    limites[rol] = v ? n : null;
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc("guardar_limite_equipos", { p_limites: limites });
  if (error) return { mensaje: null, error: error.message || "No se pudo guardar." };
  revalidatePath("/ajustes");
  return { mensaje: "Guardado. Aplica desde el siguiente inicio de sesión de cada persona.", error: null };
}

/** Por ahora solo "manual" está disponible; los demás llegan con su etapa. */
export async function usarConectorManual(_previo: EstadoAjustes): Promise<EstadoAjustes> {
  await exigirRol("admin_org");
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc("activar_conector", { p_tipo: "manual" });
  if (error) return { mensaje: null, error: error.message || "No se pudo cambiar el conector." };
  revalidatePath("/ajustes");
  return { mensaje: "Conector manual activo: el estatus se mueve desde la ficha y Tasa pone los folios.", error: null };
}

/**
 * El último folio real del año (el de la base de Trámites). Con el conector manual, sin esto no se
 * acepta ningún trabajo: Tasa no inventa un 0001 que choque con el consecutivo real.
 */
export async function fijarUltimoFolio(_previo: EstadoAjustes, formData: FormData): Promise<EstadoAjustes> {
  await exigirRol("admin_org");
  const anio = Number(formData.get("anio"));
  const ultimo = Number(String(formData.get("ultimo") ?? "").replace(/\D/g, ""));
  if (!Number.isInteger(ultimo) || ultimo < 0 || ultimo > 9999) return { mensaje: null, error: "Escribe el número del último folio (de 0 a 9999)." };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc("fijar_ultimo_folio", { p_anio: anio, p_ultimo: ultimo });
  if (error) return { mensaje: null, error: error.message || "No se pudo guardar." };
  revalidatePath("/ajustes");
  return { mensaje: "Guardado: el siguiente folio será " + String(ultimo + 1).padStart(4, "0") + ".", error: null };
}

/** Requisitos del checklist (0100): la fecha en que se revisaron; a los 90 días, Hoy avisa. Queda en la bitácora. */
export async function guardarChecklistRevisado(_previo: EstadoAjustes, formData: FormData): Promise<EstadoAjustes> {
  await exigirRol("admin_org");
  const fecha = String(formData.get("checklist_revisado") ?? "");
  if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(fecha)) return { mensaje: null, error: "Escribe la fecha de la revisión." };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc("guardar_checklist_revisado", { p_fecha: fecha });
  if (error) return { mensaje: null, error: error.message || "No se pudo guardar." };
  revalidatePath("/ajustes");
  return { mensaje: "Guardado: la herramienta ya muestra la nueva fecha.", error: null };
}

/** Contrato y acta (0101): el interruptor para abrirlos más allá de admin_org. Apagado mientras el abogado los revisa. */
export async function guardarContratosEquipo(_previo: EstadoAjustes, formData: FormData): Promise<EstadoAjustes> {
  await exigirRol("admin_org");
  const activa = formData.get("contratos_equipo") === "on";
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc("guardar_contratos_equipo", { p_activa: activa });
  if (error) return { mensaje: null, error: error.message || "No se pudo guardar." };
  revalidatePath("/ajustes");
  return { mensaje: activa ? "Guardado: contrato y acta los ve quien los tenga en Configuración (rol y nivel)." : "Guardado: contrato y acta solo para administración.", error: null };
}

/** DXF por zona (0098): el interruptor para abrirla al equipo. Apagado = solo admin_org. Queda en la bitácora. */
export async function guardarZonaEquipo(_previo: EstadoAjustes, formData: FormData): Promise<EstadoAjustes> {
  await exigirRol("admin_org");
  const activa = formData.get("zona_dxf_equipo") === "on";
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc("guardar_zona_dxf_equipo", { p_activa: activa });
  if (error) return { mensaje: null, error: error.message || "No se pudo guardar." };
  revalidatePath("/ajustes");
  return { mensaje: activa ? "Guardado: el equipo ya puede bajar zonas (con su saldo de DXF)." : "Guardado: solo administración baja zonas.", error: null };
}
