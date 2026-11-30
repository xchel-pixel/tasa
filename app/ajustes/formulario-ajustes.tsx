"use client";

import { useActionState } from "react";
import { BotonEnviar } from "@/components/boton-enviar";
import { Aviso } from "@/components/aviso";
import { fijarUltimoFolio, guardarAjustes, guardarChecklistRevisado, guardarContratosEquipo, guardarLimiteEquipos, guardarPrefijo, guardarZonaEquipo, usarConectorManual, type EstadoAjustes } from "./acciones";

const INICIAL: EstadoAjustes = { mensaje: null, error: null };
const ENTRADA =
  "mt-3 w-full rounded-lg border border-borde-campo bg-fondo px-4 py-3 text-[1.0625rem] focus:border-acento";

export default function FormularioAjustes({
  contacto,
  diaLimite,
  terminos,
  aviso,
  correoBienvenida,
  correoRechazo,
  slug,
  bonoEquipo,
  vigenciaReferidos,
  ligaPorTelefono,
  ligaPorConexion,
  nota,
  textos,
  finanzasAsigna,
}: {
  contacto: string;
  diaLimite: number;
  terminos: string;
  aviso: string;
  correoBienvenida: string;
  correoRechazo: string;
  slug: string;
  bonoEquipo: boolean;
  vigenciaReferidos: number;
  ligaPorTelefono: number;
  ligaPorConexion: number;
  nota: { tarjeta: string; liga: string; pdf: string; version: number; actualizada: string | null };
  textos: { invitar: string; clientes: string; version: number; actualizada: string | null };
  finanzasAsigna: boolean;
}) {
  const [estado, enviar] = useActionState(guardarAjustes, INICIAL);

  return (
    <form action={enviar} className="mt-6 flex flex-col gap-6">
      <div>
        <label htmlFor="contacto_soporte" className="block font-semibold">
          Contacto de soporte
        </label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Correo o teléfono que ven los comisionistas y quien no está dado de alta cuando
          necesitan ayuda. Si es un correo, las respuestas a los correos de Tasa le llegan ahí. Vacío: no se muestra
          ningún contacto.
        </p>
        <input id="contacto_soporte" name="contacto_soporte" maxLength={120} defaultValue={contacto} className={ENTRADA} />
      </div>

      <div>
        <label htmlFor="dia_limite_pago_comision" className="block font-semibold">
          Día límite para pagar comisiones
        </label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Día del mes siguiente al de las comisiones. Con 10, lo de septiembre vence el 10 de octubre; después
          sale en rojo en el inicio.
        </p>
        <input id="dia_limite_pago_comision" name="dia_limite_pago_comision" type="number" min={1} max={28} required
          defaultValue={diaLimite} className={`${ENTRADA} max-w-28`} />
      </div>

      <div>
        <label htmlFor="terminos" className="block font-semibold">Términos para los comisionistas</label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          El texto que aceptan al entrar. Si lo cambias, cada comisionista tendrá que volver a aceptarlo antes de seguir usando Tasa.
        </p>
        <textarea id="terminos" name="terminos" rows={5} maxLength={20000} defaultValue={terminos} className={ENTRADA} />
      </div>

      <div>
        <label htmlFor="aviso_privacidad" className="block font-semibold">Aviso de privacidad</label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Se publica en /privacidad y se acepta al pedir el alta en /alta/{slug}. [ENLACE] y [FECHA] los llena Tasa
          (la dirección del aviso y el día en que guardas esta versión).
        </p>
        <textarea id="aviso_privacidad" name="aviso_privacidad" rows={5} maxLength={20000} defaultValue={aviso}
          className={ENTRADA} />
      </div>

      <div>
        <label htmlFor="correo_bienvenida" className="block font-semibold">Correo de bienvenida</label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Sale al aprobar una solicitud de alta. La primera línea &quot;Asunto: …&quot; es el asunto. Tasa llena [NOMBRE], [NIVEL Y %],
          [FECHA] y [CONTACTO DE SOPORTE].
        </p>
        <textarea id="correo_bienvenida" name="correo_bienvenida" rows={8} maxLength={5000} defaultValue={correoBienvenida}
          className={ENTRADA} />
      </div>

      <div>
        <label htmlFor="correo_rechazo" className="block font-semibold">Correo de rechazo</label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          [MOTIVO OPCIONAL] es el motivo que escribas al rechazar; si no escribes, desaparece.
        </p>
        <textarea id="correo_rechazo" name="correo_rechazo" rows={4} maxLength={2000} defaultValue={correoRechazo}
          className={ENTRADA} />
      </div>

      <fieldset>
        <legend className="font-semibold">Límites de la liga de clientes (por día)</legend>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Antispam para quien llena la solicitud sin sesión. Al llegar al límite se le pide comunicarse con quien le pasó la
          liga y te llega una alerta, desde donde puedes liberar el teléfono.
        </p>
        <div className="mt-2 grid grid-cols-2 gap-2">
          <label className="block text-[0.9375rem]">
            Por teléfono
            <input name="liga_max_por_telefono" type="number" min={1} max={100} required defaultValue={ligaPorTelefono} className={ENTRADA} />
          </label>
          <label className="block text-[0.9375rem]">
            Por conexión
            <input name="liga_max_por_conexion" type="number" min={1} max={500} required defaultValue={ligaPorConexion} className={ENTRADA} />
          </label>
        </div>
      </fieldset>

      <div>
        <label htmlFor="referido_vigencia_meses" className="block font-semibold">Vigencia del bono de referidos (meses)</label>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Cuenta desde el primer trabajo pagado de cada referido. Cambiarla aplica a los referidos que todavía no arrancan;
          los que ya corren se ajustan uno por uno en la ficha del comisionista.
        </p>
        <input id="referido_vigencia_meses" name="referido_vigencia_meses" type="number" min={1} max={120} required
          defaultValue={vigenciaReferidos} className={ENTRADA} />
      </div>

      <label className="flex items-start gap-3 leading-6">
        <input type="checkbox" name="bono_referido_equipo" defaultChecked={bonoEquipo} className="mt-1 size-5 shrink-0 accent-primario" />
        <span>
          <span className="block font-semibold">Bono de referido para equipo</span>
          <span className="block text-[0.9375rem] text-secundario">
            Apagado: lo que invita el equipo es solo seguimiento. Encendido, además hay que darlo a cada persona en Equipo; el
            bono cuenta dentro del tope de 30%.
          </span>
        </span>
      </label>

      <fieldset>
        <legend className="font-semibold">Nota de independencia</legend>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          Lo que ve el cliente cuando llega por un comisionista: que el despacho es independiente y el comisionista es aliado
          comercial. {"{nombre}"} se cambia por el nombre para mostrar del comisionista. En las ligas del equipo y de
          Administración no se muestra. Versión {nota.version}
          {nota.actualizada ? `, cambiada el ${nota.actualizada}` : ""}; cada cambio queda en bitácora.
        </p>
        <label className="mt-3 block text-[0.9375rem]">
          En la tarjeta, debajo de &quot;Solicita tu avalúo o cotización&quot;
          <textarea name="nota_tarjeta" rows={3} required maxLength={600} defaultValue={nota.tarjeta} className={ENTRADA} />
        </label>
        <label className="mt-3 block text-[0.9375rem]">
          En la liga de cliente (antes de enviar), en &quot;Recibimos tu solicitud&quot; y en su correo
          <textarea name="nota_liga" rows={7} required maxLength={2000} defaultValue={nota.liga} className={ENTRADA} />
        </label>
        <label className="mt-3 block text-[0.9375rem]">
          Pie del PDF de la cotización
          <input name="nota_pdf" required maxLength={160} defaultValue={nota.pdf} className={ENTRADA} />
        </label>
      </fieldset>

      <fieldset>
        <legend className="font-semibold">Mensajes de WhatsApp</legend>
        <p className="mt-1 text-[0.9375rem] leading-6 text-secundario">
          El texto que se manda con &quot;Enviar por WhatsApp&quot;. {"{liga}"} se cambia por la liga de quien lo comparte y es
          obligatoria. Versión {textos.version}
          {textos.actualizada ? `, cambiada el ${textos.actualizada}` : ""}; cada cambio queda en bitácora.
        </p>
        <label className="mt-3 block text-[0.9375rem]">
          Invita a un comisionista
          <textarea name="texto_invitar" rows={4} required maxLength={500} defaultValue={textos.invitar} className={ENTRADA} />
        </label>
        <label className="mt-3 block text-[0.9375rem]">
          Para tus clientes
          <textarea name="texto_clientes" rows={3} required maxLength={500} defaultValue={textos.clientes} className={ENTRADA} />
        </label>
      </fieldset>

      <label className="flex items-start gap-3 leading-6">
        <input type="checkbox" name="finanzas_asigna" defaultChecked={finanzasAsigna} className="mt-1 size-5 shrink-0 accent-primario" />
        <span>
          <span className="block font-semibold">Finanzas también asigna comisionistas</span>
          <span className="block text-[0.9375rem] text-secundario">
            Asignar o cambiar el comisionista de un trámite, marcar si genera comisión y traer trámites de Notion. Apagado: solo
            admin_org.
          </span>
        </span>
      </label>

      <Aviso estado={estado} />
      <BotonEnviar pendiente="Guardando…">Guardar</BotonEnviar>
    </form>
  );
}

/** El último folio real del año: sin él, con el conector manual no se acepta ningún trabajo. */
export function FormularioUltimoFolio({ anio, prefijo, ultimo }: { anio: number; prefijo: string; ultimo: number | null }) {
  const [estado, enviar] = useActionState(fijarUltimoFolio, INICIAL);
  return (
    <form action={enviar} className="mt-6 flex flex-col gap-3">
      <input type="hidden" name="anio" value={anio} />
      <label htmlFor="ultimo_folio" className="block font-semibold">Último folio real de {anio}</label>
      <p className="-mt-2 text-[0.9375rem] leading-6 text-secundario">
        {ultimo === null
          ? "Sin capturar: con el conector manual no se puede aceptar ningún trabajo hasta que escribas el último folio de la base de Trámites (0 si el año arranca)."
          : `Capturado: ${prefijo}-${anio}-${String(ultimo).padStart(4, "0")}. Con el conector manual, el siguiente será el ${String(ultimo + 1).padStart(4, "0")}. Con Notion, los folios los pone Notion.`}
      </p>
      <input id="ultimo_folio" name="ultimo" inputMode="numeric" required maxLength={4} defaultValue={ultimo ?? ""}
        className={`${ENTRADA.replace("mt-3 ", "")} max-w-40`} />
      <BotonEnviar variante="secundario">Guardar último folio</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}

/** El prefijo de los folios que genera Tasa. */
export function FormularioPrefijo({ prefijo }: { prefijo: string }) {
  const [estado, enviar] = useActionState(guardarPrefijo, INICIAL);
  return (
    <form action={enviar} className="mt-3 flex flex-col gap-3">
      <label htmlFor="prefijo_folio" className="block font-semibold">Prefijo de folio</label>
      <p className="-mt-2 text-[0.9375rem] leading-6 text-secundario">
        Con el conector manual, Tasa pone el folio al aceptarse un trabajo: PREFIJO-AAAA-NNNN. Cambiarlo aplica a los
        siguientes; los que ya tienen folio no cambian.
      </p>
      <input id="prefijo_folio" name="prefijo_folio" required maxLength={6} defaultValue={prefijo}
        className={`${ENTRADA.replace("mt-3 ", "")} max-w-40 uppercase`} />
      <BotonEnviar variante="secundario">Guardar prefijo</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}

const ROLES_EQUIPOS = [["comisionista", "Comisionista"], ["equipo", "Equipo"], ["finanzas", "Finanzas"], ["admin_marca", "Admin de marca"]] as const;

/** Cuántos equipos a la vez por rol (0076). */
export function FormularioLimiteEquipos({ limites }: { limites: Record<string, number | null | undefined> }) {
  const [estado, enviar] = useActionState(guardarLimiteEquipos, INICIAL);
  return (
    <form action={enviar} className="mt-3 flex flex-col gap-3">
      <p className="text-[0.9375rem] leading-6 text-secundario">
        Al entrar en un equipo más, se cierra la sesión que lleva más tiempo sin usarse y se le avisa. Vacío = sin límite.
        Administración de la organización siempre sin límite. Las sesiones sin uso en 30 días se cierran solas.
      </p>
      <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
        {ROLES_EQUIPOS.map(([rol, nombre]) => (
          <label key={rol} className="block text-[0.9375rem] font-semibold">{nombre}
            <input name={rol} type="number" inputMode="numeric" min={1} max={20} defaultValue={limites[rol] ?? ""}
              className={`${ENTRADA.replace("mt-3 ", "mt-1 ")}`} />
          </label>
        ))}
      </div>
      <BotonEnviar variante="secundario">Guardar límite de equipos</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}

/** Volver a manual si el conector activo es otro (hoy solo manual está disponible). */
export function VolverAManual() {
  const [estado, enviar] = useActionState(usarConectorManual, INICIAL);
  return (
    <form action={enviar} className="mt-3 flex flex-col gap-2">
      <BotonEnviar variante="secundario">Usar el conector manual</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}

/** DXF por zona (0098): abrirla al equipo. Apagado por omisión. */
export function FormularioZonaEquipo({ activa }: { activa: boolean }) {
  const [estado, enviar] = useActionState(guardarZonaEquipo, INICIAL);
  return (
    <form action={enviar} className="mt-3 flex flex-col gap-3">
      <p className="text-[0.9375rem] leading-6 text-secundario">
        Hasta 25 ha por zona, 5 zonas al día por persona y 20 por la organización. Cada zona cuesta 10 DXF del saldo de la
        persona. Los comisionistas nunca la tienen.
      </p>
      <label className="flex items-center gap-2 text-[0.9375rem] font-semibold">
        <input type="checkbox" name="zona_dxf_equipo" defaultChecked={activa} className="h-5 w-5 accent-primario" />
        El equipo puede bajar DXF por zona
      </label>
      <BotonEnviar variante="secundario">Guardar</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}

/** Contrato y acta (0101): abrirlos más allá de admin_org. Apagado por omisión. */
export function FormularioContratosEquipo({ activa }: { activa: boolean }) {
  const [estado, enviar] = useActionState(guardarContratosEquipo, INICIAL);
  return (
    <form action={enviar} className="mt-3 flex flex-col gap-3">
      <p className="text-[0.9375rem] leading-6 text-secundario">
        Mientras el abogado los revisa, solo administración los ve. Prendido, los ve quien los tenga en Configuración (por
        rol y, para comisionistas, por nivel).
      </p>
      <label className="flex items-center gap-2 text-[0.9375rem] font-semibold">
        <input type="checkbox" name="contratos_equipo" defaultChecked={activa} className="h-5 w-5 accent-primario" />
        Abrir contrato y acta al equipo y comisionistas
      </label>
      <BotonEnviar variante="secundario">Guardar</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}

/** Requisitos del checklist de documentos (0100): fecha de la última revisión. */
export function FormularioChecklistRevisado({ fecha }: { fecha: string }) {
  const [estado, enviar] = useActionState(guardarChecklistRevisado, INICIAL);
  return (
    <form action={enviar} className="mt-3 flex flex-col gap-3">
      <p className="text-[0.9375rem] leading-6 text-secundario">
        La herramienta muestra esta fecha arriba y en su PDF. A los 90 días sin actualizarla, Hoy te avisa que conviene revisar
        los requisitos de Infonavit, Fovissste, bancos y notarías.
      </p>
      <label className="block text-[0.9375rem] font-semibold">Requisitos revisados el
        <input type="date" name="checklist_revisado" defaultValue={fecha} required className={ENTRADA.replace("mt-3 ", "mt-1 ")} />
      </label>
      <BotonEnviar variante="secundario">Guardar fecha</BotonEnviar>
      <Aviso estado={estado} />
    </form>
  );
}
