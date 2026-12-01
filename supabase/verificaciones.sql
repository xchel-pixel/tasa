-- ============================================================
-- VERIFICACIONES — corren sobre la semilla de prueba y no dejan rastro.
--
-- Todo va dentro de begin … rollback: se puede correr las veces que
-- sea en el editor SQL de Supabase. Si algo falla, se detiene con el
-- mensaje de qué regla no se cumplió. Si todo pasa, el último aviso es
-- "Verificaciones correctas".
--
-- Las mismas secciones (`-- @@ Nombre`) las corre vitest, una prueba
-- por sección: `npm test`.
--
-- Las pruebas de RLS se hacen pasar por la persona de verdad
-- (`como()`): el editor corre como `postgres`, y ahí el RLS no aplica.
-- Las secciones dependen de las anteriores: van en orden.
-- ============================================================

begin;

-- Amarra un usuario de autenticación a cada persona de la semilla que
-- todavía no tenga (Xchel ya puede tener el suyo si entró con su correo).
insert into auth.users (id, email)
select gen_random_uuid(), correo from personas
 where (correo like '%@tasa.test' or correo like 'xchel%@arqosuv.com') and user_id is null;

-- Sin usuario, mi_org() lee tasa.org: lo que se inserta como postgres
-- nace en XG.
select set_config('tasa.org', 'a0000000-0000-4000-8000-000000000001', false);

create function pg_temp.xg() returns uuid language sql as $$ select 'a0000000-0000-4000-8000-000000000001'::uuid $$;
create function pg_temp.notion_xg() returns uuid language sql as $$ select 'a0000000-0000-4000-8000-0000000000c2'::uuid $$;

-- De vuelta a postgres, como sistema dentro de XG.
create function pg_temp.sistema() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('tasa.org', 'a0000000-0000-4000-8000-000000000001', true);
end;
$$;

-- Cambia la sesión a la persona con ese correo (o a anon si es nulo).
create function pg_temp.como(p_correo text) returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  if p_correo is null then
    perform set_config('request.jwt.claims', '', true);
    perform set_config('tasa.org', '', true);
    perform set_config('role', 'anon', true);
  else
    perform set_config('request.jwt.claims',
      json_build_object('sub', (select user_id from personas where correo = p_correo))::text, true);
    perform set_config('role', 'authenticated', true);
  end if;
end;
$$;

-- Corre `p_sql` y exige que truene con un mensaje que contenga `p_fragmento`.
create function pg_temp.debe_fallar(p_sql text, p_fragmento text, p_que text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm ilike '%' || p_fragmento || '%' then
      raise notice 'ok — %', p_que;
      return;
    end if;
    raise exception 'FALLA — %: tronó, pero con otro error: %', p_que, sqlerrm;
  end;
  raise exception 'FALLA — %: debía rechazarse y pasó', p_que;
end;
$$;

create function pg_temp.igual(p_real anyelement, p_esperado anyelement, p_que text) returns void language plpgsql as $$
begin
  if p_real is distinct from p_esperado then
    raise exception 'FALLA — %: esperaba %, salió %', p_que, p_esperado, p_real;
  end if;
  raise notice 'ok — %', p_que;
end;
$$;

-- Un RFC de prueba con su dígito verificador correcto.
create function pg_temp.rfc(p_base text) returns text language sql as $$ select p_base || rfc_digito(p_base) $$;

grant execute on all functions in schema pg_temp to anon, authenticated;

-- @@ Niveles
do $$
declare
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto  uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  carla uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
begin
  perform pg_temp.igual((select promedio from calcular_nivel(pg_temp.xg(), ana, '2026-07-01')), 36000::numeric,
    'Ana para julio: solo junio cuenta (alta en junio) → 36,000 / 1');
  perform pg_temp.igual((select porcentaje from calcular_nivel(pg_temp.xg(), ana, '2026-07-01')), 12.50::numeric,
    'Ana para julio: 36,000 ≥ 30,000 → Socio 12.5%');
  perform pg_temp.igual((select promedio from calcular_nivel(pg_temp.xg(), ana, '2026-08-01')), 18000::numeric,
    'Ana para agosto: jun + jul (julio en cero cuenta) → 18,000');
  perform pg_temp.igual((select promedio from calcular_nivel(pg_temp.xg(), ana, '2026-09-01')), 12000::numeric,
    'Ana para septiembre: jun-jul-ago → 12,000, Aliado');
  perform pg_temp.igual((select porcentaje from calcular_nivel(pg_temp.xg(), ana, '2026-10-01')), 5.00::numeric,
    'Ana para octubre: junio sale de la ventana → 0, Enlace 5%');
  perform pg_temp.igual((select meses_considerados from calcular_nivel(pg_temp.xg(), ana, '2026-12-01')), 3::smallint,
    'La ventana nunca pasa de 3 meses');
  perform pg_temp.igual((select meses_considerados from calcular_nivel(pg_temp.xg(), beto, '2026-10-01')), 2::smallint,
    'Beto (alta agosto): para octubre cuenta ago y sep');
  perform pg_temp.igual((select meses_considerados from calcular_nivel(pg_temp.xg(), carla, '2026-10-01')), 1::smallint,
    'Carla (alta 15 sep): para octubre cuenta solo sep');
  perform pg_temp.igual((select meses_considerados from calcular_nivel(pg_temp.xg(), beto, '2026-08-01')), 0::smallint,
    'Beto para agosto: todavía no estaba dado de alta en la ventana → 0 meses, Enlace');

  update comisionistas set porcentaje_forzado = 20 where persona_id = carla;
  perform pg_temp.igual((select porcentaje from calcular_nivel(pg_temp.xg(), carla, '2026-10-01')), 20::numeric,
    'Élite: el porcentaje forzado manda en el cálculo');
  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), carla, '2026-11-01'), 20::numeric,
    'Élite: también en el porcentaje vigente');
  perform pg_temp.igual(porcentaje_es_provisional(pg_temp.xg(), carla, '2026-11-01'), false,
    'Élite nunca es provisional');
  update comisionistas set porcentaje_forzado = null where persona_id = carla;
end;
$$;

-- @@ Devengo y pagos
do $$
declare
  t5   uuid := (select id from solicitudes where folio = 'MGP-2026-9005');
  t7   uuid := (select id from solicitudes where folio = 'MGP-2026-9007');
  t8   uuid := (select id from solicitudes where folio = 'MGP-2026-9008');
  t9   uuid := (select id from solicitudes where folio = 'MGP-2026-9009');
begin
  -- Trabajo 8 (Beto): 6,000. 3,000 confirmados el 26 sep; falta la otra mitad.
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = t8), 0::bigint,
    'Sin el 100% no hay comisión');

  -- La otra mitad llega con fecha 28 sep, pero septiembre ya está aprobado.
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia)
  values (t8, 'directo', 3000, '2026-09-28', 'SPEI tardío');
  update pagos set estado = 'confirmado' where referencia = 'SPEI tardío';

  perform pg_temp.igual((select pagado_en from solicitudes where id = t8), date '2026-09-28',
    'pagado_en es la fecha del pago que completa el 100% (28 sep)');
  perform pg_temp.igual((select mes_cierre from solicitudes where id = t8), date '2026-10-01',
    'Septiembre ya estaba aprobado → el trabajo cae en octubre');
  perform pg_temp.igual((select monto from comisiones where solicitud_id = t8), 300.00::numeric,
    'Beto: 5% (su nivel de octubre) de 6,000');
  perform pg_temp.igual((select provisional from comisiones where solicitud_id = t8), false,
    'El nivel de octubre ya existe: no es provisional');
  perform pg_temp.igual((select estatus_publico from solicitudes where id = t8), 'pagado'::text,
    'El trabajo pasa a "pagado"');
  perform pg_temp.igual((select count(*) from historial_estatus
                          where solicitud_id = t8 and estatus_publico = 'pagado'), 1::bigint,
    'El cambio a "pagado" queda en el historial para avisar por correo');

  -- Orden por fecha de pago, no por orden de confirmación.
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia)
  values (t7, 'directo', 9000, '2026-10-01', 'anterior');
  update pagos set estado = 'confirmado' where referencia = 'anterior';
  perform pg_temp.igual((select pagado_en from solicitudes where id = t7), date '2026-10-02',
    'Se completa con el pago del 2 oct aunque el del 1 oct se confirmó después');

  perform pg_temp.debe_fallar(
    format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, referencia)
              values (%L, 'directo', 1, '2026-10-01', 'x')$q$, t9),
    'ya está pagado', 'No se reciben pagos de un trabajo pagado');

  -- Trabajo 5: total 13,920 (12,000 + IVA). Confirmar de más se bloquea.
  update pagos set estado = 'confirmado' where solicitud_id = t5 and estado = 'reportado';
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia)
  values (t5, 'directo', 9000, hoy_mx(), 'de más');
  perform pg_temp.debe_fallar(
    format($q$update pagos set estado = 'confirmado' where solicitud_id = %L and referencia = 'de más'$q$, t5),
    'pasaría del total', 'Lo confirmado no puede pasar del total');
  perform pg_temp.debe_fallar(
    format($q$update pagos set monto = 1 where solicitud_id = %L and referencia = 'de más'$q$, t5),
    'no se edita', 'Un pago reportado no se edita');
  perform pg_temp.debe_fallar(
    format($q$update pagos set estado = 'rechazado' where solicitud_id = %L and referencia = 'de más'$q$, t5),
    'rechazo_con_motivo', 'Rechazar exige motivo');
  perform pg_temp.debe_fallar(
    format($q$update pagos set estado = 'reportado' where solicitud_id = %L and estado = 'confirmado'$q$, t5),
    'ya no cambia', 'Un pago confirmado no regresa');
  perform pg_temp.debe_fallar(
    format($q$update solicitudes set monto_honorarios = 1 where id = %L$q$, t9),
    'ya está pagado', 'Los montos de un trabajo pagado no cambian');
end;
$$;

-- @@ Tope 30%
do $$
declare
  t9  uuid := (select id from solicitudes where folio = 'MGP-2026-9009');
  ana uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
begin
  -- Trabajo 9: honorarios 36,000 → tope 10,800. Ya tiene 1,800 (junio).
  insert into comisiones (comisionista_id, solicitud_id, tipo, monto, mes)
  values (ana, t9, 'bono', 9000, '2026-10-01');
  perform pg_temp.igual((select sum(monto) from comisiones where solicitud_id = t9), 10800.00::numeric,
    'Hasta el 30% exacto se permite');
  perform pg_temp.debe_fallar(
    format($q$insert into comisiones (comisionista_id, solicitud_id, tipo, monto, mes)
              values (%L, %L, 'ajuste', 0.01, '2026-10-01')$q$, ana, t9),
    'Tope de 30%', 'Un centavo arriba del 30% se bloquea');
  perform pg_temp.debe_fallar(
    format($q$insert into comisiones (comisionista_id, solicitud_id, tipo, monto, mes)
              values (%L, %L, 'referido', 100, '2026-10-01')$q$, ana, t9),
    'Tope de 30%', 'El referido también cuenta para el tope');
  insert into comisiones (comisionista_id, solicitud_id, tipo, monto, mes, nota)
  values (ana, t9, 'cargo', -500, '2026-10-01', 'prueba');
  raise notice 'ok — los cargos no cuentan para el tope';
  delete from comisiones where solicitud_id = t9 and nota = 'prueba';
end;
$$;

-- @@ Cierre
do $$
declare
  t9    uuid := (select id from solicitudes where folio = 'MGP-2026-9009');
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  c_jun uuid := (select id from comisiones where solicitud_id = t9 and tipo = 'comision');
begin
  perform pg_temp.debe_fallar(
    format($q$select ejecutar_preparacion_cierre(pg_temp.xg(), %L, null)$q$, mes_de(hoy_mx())),
    'no ha terminado', 'El mes en curso no se prepara antes del corte');
  perform pg_temp.debe_fallar(
    $q$update cierres set resumen = '{}' where mes = '2026-09-01'$q$,
    'no se reabre', 'Un cierre aprobado no se modifica');
  perform pg_temp.debe_fallar(
    $q$delete from cierres where mes = '2026-09-01'$q$,
    'no se borra', 'Un cierre aprobado no se borra');
  perform pg_temp.debe_fallar(
    format($q$update comisiones set monto = 1 where id = %L$q$, c_jun),
    'solo se puede marcar como pagada', 'La comisión de un mes cerrado no cambia de monto');
  perform pg_temp.debe_fallar(
    format($q$delete from comisiones where id = %L$q$, c_jun),
    'registra un cargo', 'La comisión de un mes cerrado no se borra');
  perform pg_temp.debe_fallar(
    format($q$insert into comisiones (comisionista_id, tipo, monto, mes) values (%L, 'ajuste', 10, '2026-09-01')$q$, ana),
    'ya está cerrado', 'No entra nada nuevo a un mes cerrado');

  update comisiones set estado = 'pagada', pagada_en = '2026-07-05' where id = c_jun;
  raise notice 'ok — lo de un mes cerrado sí se marca pagado';
  perform pg_temp.debe_fallar(
    $q$update comisiones set estado = 'pagada', pagada_en = '2026-10-05' where mes = '2026-10-01' and tipo = 'comision'$q$,
    'cierre aprobado', 'Lo de un mes abierto no se marca pagado');

  -- Cancelar un trabajo cuyo mes ya cerró: entra un cargo, no se borra.
  perform cancelar_trabajo(t9, 'El cliente desistió');
  perform pg_temp.igual(
    (select monto from comisiones where solicitud_id = t9 and tipo = 'cargo'),
    -1800.00::numeric, 'Cancelación posterior al cierre → cargo de -1,800 en el mes abierto');
  perform pg_temp.igual(
    (select count(*) from comisiones where solicitud_id = t9 and tipo = 'bono'), 0::bigint,
    'El bono de un mes abierto se borra al cancelar');
  perform pg_temp.igual(
    (select count(*) from comisiones where id = c_jun), 1::bigint,
    'La comisión de junio sigue intacta');
end;
$$;

-- @@ Lectura de Notion
do $$
declare
  t4  uuid := (select id from solicitudes where externo_id = 'simulado-0004');
  t10 uuid := (select id from solicitudes where organizacion_id = pg_temp.xg() and estatus_publico = 'pagado' and externo_id is not null order by folio limit 1);
begin
  perform pg_temp.igual(
    registrar_lectura(pg_temp.notion_xg(), 'simulado-0004', 'Pendiente de folio – Inmobiliaria Norte', 'Por asignar', null),
    'actualizado'::text, 'Página sin folio: solo se anota la etapa externa');
  perform pg_temp.igual((select folio from solicitudes where id = t4), 'MGP-2026-9011'::text,
    'Un título sin folio no borra el folio que ya tiene');

  perform pg_temp.igual(
    registrar_lectura(pg_temp.notion_xg(), 'simulado-0004', 'MGP-2026-0590 Inmobiliaria Norte', 'Por asignar', '2026-10-30'),
    'actualizado'::text, 'Aparece el folio en el título');
  perform pg_temp.igual((select folio from solicitudes where id = t4), 'MGP-2026-0590'::text,
    'Tasa copia el folio del título');
  perform pg_temp.igual((select estatus_publico from solicitudes where id = t4), 'visita_agendada'::text,
    'Con fecha de visita, "Por asignar" se muestra como visita agendada');

  perform registrar_lectura(pg_temp.notion_xg(), 'simulado-0004', 'MGP-2026-0590 Inmobiliaria Norte', 'En proceso', '2026-10-30');
  perform pg_temp.igual((select estatus_publico from solicitudes where id = t4), 'en_elaboracion'::text,
    '"En proceso" → en elaboración');

  perform registrar_lectura(pg_temp.notion_xg(), 'simulado-0004', 'MGP-2026-0590 Inmobiliaria Norte', 'Etapa nueva', null);
  perform pg_temp.igual((select estatus_publico from solicitudes where id = t4), 'en_elaboracion'::text,
    'Una etapa que no está en el mapeo no mueve el estatus');

  perform registrar_lectura(pg_temp.notion_xg(), 'simulado-0004', 'MGP-2026-0590 Inmobiliaria Norte', 'Cancelado', null);
  perform pg_temp.igual((select estado from solicitudes where id = t4), 'cancelada'::text,
    'Cancelado en Notion cancela el trabajo en Tasa (0034)');
  perform registrar_lectura(pg_temp.notion_xg(), 'simulado-0004', 'MGP-2026-0590 Inmobiliaria Norte', 'Cancelado', null);
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = t4 and resuelta_en is null) <= 1, true,
    'Leer otra vez no duplica nada');

  perform registrar_lectura(pg_temp.notion_xg(), (select externo_id from solicitudes where id = t10), (select folio from solicitudes where id = t10), 'En proceso', null);
  perform pg_temp.igual((select estatus_publico from solicitudes where id = t10), 'pagado'::text,
    'Notion no pisa el "pagado" de Tasa');
  perform pg_temp.igual(registrar_lectura(pg_temp.notion_xg(), 'no-existe', 'x', 'En proceso', null), 'sin_trabajo'::text,
    'Una página que no es de Tasa se ignora');
end;
$$;

-- @@ Permisos explícitos (GRANT)
-- El proyecto no expone tablas automáticamente: todo permiso sale de
-- 0010_permisos.sql. Aquí se comprueba contra el catálogo de la base.
do $$
declare
  v text;
begin
  select string_agg(table_name || ':' || privilege_type, ', ') into v
    from information_schema.role_table_grants
   where table_schema = 'public' and grantee = 'anon';
  perform pg_temp.igual(v, null::text, 'anon no tiene ningún permiso sobre ninguna tabla');

  select string_agg(p.proname, ', ' order by p.proname) into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  perform pg_temp.igual(v, 'alta_admite_csf, aviso_privacidad_publico, cliente_admite_adjunto, confirmar_alta, contacto_soporte, correo_en_padron, datos_alta_publica, datos_liga_cliente, datos_tarjeta, insignia_tarjeta, invitado_por, organizaciones_con_alta, pedir_alta, pedir_por_liga, registrar_clic_tarjeta, registrar_evento_tarjeta, solo_lectura_si_ver_como, ver_como_activo'::text,
    'anon solo ejecuta lo de la pantalla de acceso, la solicitud de alta y el aviso de privacidad');

  select string_agg(c.relname, ', ' order by c.relname) into v
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'
     and not has_table_privilege('authenticated', c.oid, 'select');
  -- Excepciones a propósito: los datos catastrales solo se leen por función (catastro_ficha, 0059), nunca directo;
  -- la huella de la clave de humo (0072) no la lee nadie, solo es_humo(); las sesiones de humo (0076), solo al_entrar y Accesos.
  perform pg_temp.igual(v, 'calendario_ligas, catastro_bloqueo_correos, catastro_fallas, catastro_mosaicos, catastro_predios, catastro_propietarios, catastro_versiones, humo_huella, sesiones_humo'::text,
    'authenticated puede leer todas las tablas (el RLS filtra las filas), salvo las catastrales, la huella de humo y las ligas de calendario (0091: solo por función)');

  select string_agg(c.relname, ', ' order by c.relname) into v
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;
  perform pg_temp.igual(v, null::text, 'Todas las tablas tienen RLS encendido');

  perform pg_temp.igual(has_table_privilege('authenticated', 'pagos', 'delete'), false,
    'Nadie borra pagos');
  perform pg_temp.igual(has_table_privilege('authenticated', 'bitacora', 'insert'), false,
    'Nadie escribe la bitácora a mano');
  perform pg_temp.igual(has_function_privilege('authenticated', 'ejecutar_aprobacion_cierre(uuid, date, uuid)', 'execute'), false,
    'La aprobación interna del cierre no se alcanza desde la app');
  perform pg_temp.igual(has_function_privilege('authenticated', 'vencer_cotizaciones()', 'execute'), false,
    'Vencer cotizaciones es solo del cron');
  perform pg_temp.igual(has_function_privilege('service_role', 'vencer_cotizaciones()', 'execute'), true,
    'El cron sí vence cotizaciones');
end;
$$;

-- @@ Permisos (RLS)
do $$
declare
  t5 uuid := (select id from solicitudes where folio = 'MGP-2026-9005');
  t6 uuid := (select id from solicitudes where folio = 'MGP-2026-9006');
  t7 uuid := (select id from solicitudes where folio = 'MGP-2026-9007');
  avaluo uuid := (select id from servicios where organizacion_id = pg_temp.xg() and nombre = 'Avalúo Comercial');
  beto uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
begin
  perform pg_temp.como('xchel+beto@arqosuv.com');

  perform pg_temp.igual((select count(*) from solicitudes), 3::bigint, 'Beto ve solo sus 3 trabajos');
  perform pg_temp.igual((select count(*) from comisiones where comisionista_id <> beto), 0::bigint,
    'Beto no ve comisiones ajenas');
  perform pg_temp.igual((select count(*) from personas), 1::bigint, 'Beto solo ve su propia persona');
  perform pg_temp.igual((select count(*) from bitacora), 0::bigint, 'Beto no ve la bitácora');
  perform pg_temp.igual((select count(*) from alertas), 0::bigint, 'Beto no ve alertas');
  perform pg_temp.igual((select count(*) from cuentas_receptoras), 2::bigint,
    'Beto ve solo las cuentas de sus trabajos (ROMI y Scotiabank)');

  perform pg_temp.debe_fallar(
    format($q$insert into solicitudes (comisionista_id, tipo, servicio_id, inmueble_direccion, cliente_nombre, monto_honorarios)
              values (%L, 'cotizacion', %L, 'x', 'y', 1000)$q$, beto, avaluo),
    'row-level security', 'El comisionista no pone montos al solicitar');
  execute format($q$insert into solicitudes (comisionista_id, tipo, servicio_id, inmueble_direccion, cliente_nombre)
                    values (%L, 'cotizacion', %L, 'Calle Nueva 1', 'Cliente Nuevo')$q$, beto, avaluo);
  raise notice 'ok — el comisionista sí puede pedir una solicitud limpia';

  perform pg_temp.debe_fallar(
    format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, nota, reportado_por)
              values (%L, 'aviso', 100, current_date, 'x', %L)$q$, t6, beto),
    'row-level security', 'No se reporta pago en un trabajo ajeno');
  perform pg_temp.debe_fallar(
    format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por)
              values (%L, 'directo', 100, current_date, 'x', %L)$q$, t5, beto),
    'row-level security', 'El comisionista no registra pagos directos');
  -- Un UPDATE que el RLS no deja ver no truena: toca cero filas.
  execute format($q$update pagos set estado = 'confirmado' where solicitud_id = %L$q$, t5);
  perform pg_temp.igual((select count(*) from pagos where solicitud_id = t5 and estado = 'reportado'), 1::bigint,
    'El comisionista no confirma pagos (su intento no toca nada)');
  perform pg_temp.debe_fallar(
    $q$select ejecutar_aprobacion_cierre(pg_temp.xg(), '2026-10-01', null)$q$,
    'permission denied', 'La función interna del cierre no se alcanza desde el navegador');
  perform pg_temp.debe_fallar(
    $q$select preparar_cierre('2026-09-01')$q$,
    'Solo finanzas', 'El comisionista no prepara cierres');
  perform pg_temp.debe_fallar(
    $q$select registrar_lectura(pg_temp.notion_xg(), 'simulado-0005', 'x', 'Entregado', null)$q$,
    'Solo admin_org sincroniza', 'El comisionista no escribe estatus del conector');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(
    $q$select aprobar_cierre('2026-09-01')$q$,
    'Solo admin_org', 'Finanzas no aprueba cierres');
  perform pg_temp.debe_fallar(
    format($q$update solicitudes set cuenta_receptora_id = (select id from cuentas_receptoras where banco = 'Banregio') where id = %L$q$, t7),
    'solo admin_org', 'Finanzas no cambia la cuenta de un trabajo con pagos confirmados');
  perform pg_temp.igual((select count(*) from bitacora), 0::bigint, 'Finanzas no ve la bitácora');
  -- Desde 0034, Cancelado en Notion ya no deja alerta si no hay dinero: se pone una de conector para ver el permiso.
  perform pg_temp.sistema();
  insert into alertas (organizacion_id, tipo, conector_id, codigo, mensaje)
  values (pg_temp.xg(), 'conector', pg_temp.notion_xg(), 'otro', 'Alerta de prueba para el permiso');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) > 0 from alertas), true, 'Finanzas sí ve las alertas');
  perform pg_temp.sistema();
  delete from alertas where mensaje = 'Alerta de prueba para el permiso';
  perform pg_temp.como('gaby@tasa.test');

  perform pg_temp.como('xchel@arqosuv.com');
  execute format($q$update solicitudes set cuenta_receptora_id = (select id from cuentas_receptoras where banco = 'Banregio') where id = %L$q$, t7);
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'solicitudes' and registro_id = t7::text
        and antes->>'cuenta_receptora_id' is distinct from despues->>'cuenta_receptora_id'
        and rol = 'admin_org'), 1::bigint,
    'admin_org sí cambia la cuenta, y queda en bitácora con antes y después');

  perform pg_temp.como(null);
  perform pg_temp.debe_fallar($q$select count(*) from solicitudes$q$, 'permission denied',
    'anon no lee solicitudes');
  perform pg_temp.debe_fallar($q$select count(*) from personas$q$, 'permission denied',
    'anon no lee personas');
  perform pg_temp.debe_fallar($q$select count(*) from cuentas_receptoras$q$, 'permission denied',
    'anon no lee cuentas');
  perform pg_temp.debe_fallar($q$select count(*) from alertas$q$, 'permission denied',
    'anon no lee alertas');

  perform pg_temp.sistema();
end;
$$;

-- @@ Ajustes y contacto
do $$
begin
  perform pg_temp.igual(contacto_soporte(), null::text, 'Sin contacto configurado, no hay contacto');
  perform pg_temp.igual((select nombre from marcas where clave = 'XG'), 'XG'::text,
    'La marca XG no muestra el nombre de una persona');

  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from ajustes), 1::bigint, 'El comisionista lee los ajustes');
  update ajustes set contacto_soporte = 'intruso';
  perform pg_temp.igual(contacto_soporte(), null::text, 'El comisionista no cambia el contacto');

  perform pg_temp.como('xchel@arqosuv.com');
  update ajustes set contacto_soporte = '  soporte@tasa.test ';
  perform pg_temp.igual(contacto_soporte(), 'soporte@tasa.test'::text, 'admin_org configura el contacto de su organización');
  perform pg_temp.igual((select contacto_soporte from ajustes where organizacion_id <> pg_temp.xg()), null::text,
    'Y no toca el de otra organización (ni lo ve)');
  update ajustes_plataforma set contacto_soporte = 'plataforma@tasa.test';

  perform pg_temp.como('xchel+demo@arqosuv.com');
  perform pg_temp.igual(contacto_soporte(), 'soporte@demo.test'::text, 'Cada organización ve su propio contacto');

  perform pg_temp.como(null);
  perform pg_temp.igual(contacto_soporte(), 'plataforma@tasa.test'::text,
    'Sin sesión se ve el contacto de plataforma (no se sabe de qué organización es)');
  perform pg_temp.debe_fallar($q$select * from ajustes$q$, 'permission denied',
    'Sin sesión no se lee la tabla de ajustes');

  perform pg_temp.sistema();
  update ajustes set contacto_soporte = null where organizacion_id = pg_temp.xg();
  update ajustes_plataforma set contacto_soporte = null;
end;
$$;

-- @@ Alias de cuenta
-- La cuenta se nombra por su alias en todo lo que es etiqueta; el
-- titular legal solo acompaña a la CLABE.
do $$
begin
  perform pg_temp.igual(
    (select string_agg(alias, ', ' order by alias) from cuentas_receptoras where organizacion_id = pg_temp.xg()),
    'Banregio AP73, ROMI, Scotiabank XG'::text, 'Cada cuenta tiene su alias');
  perform pg_temp.igual(
    (select titular from cuentas_receptoras where alias = 'Scotiabank XG'), 'Xchel Guerrero'::text,
    'El titular real se conserva para los datos bancarios');
  perform pg_temp.igual(resumen_del_mes(pg_temp.xg(), '2026-10-01')::text like '%Scotiabank XG%', true,
    'El resumen del cierre agrupa por alias');
  perform pg_temp.igual(resumen_del_mes(pg_temp.xg(), '2026-10-01')::text like '%Xchel Guerrero%', false,
    'El resumen del cierre no muestra el titular');
  perform pg_temp.debe_fallar($q$update cuentas_receptoras set alias = '' where alias = 'ROMI'$q$,
    'cuentas_alias_corto', 'El alias no puede quedar vacío');
end;
$$;

-- @@ Porcentaje provisional
-- Va al final porque cierra octubre: simula que hoy es 5 de noviembre.
do $$
declare
  t5   uuid := (select id from solicitudes where folio = 'MGP-2026-9005');
  t10  uuid := (select id from solicitudes where folio = 'MGP-2026-9010');
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
begin
  -- Hacia abajo (lo dejó la semilla): Ana nació provisional al 10% y su
  -- nivel real de octubre es 5%. Se respeta el 10%.
  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), ana, '2026-10-01'), 5.00::numeric,
    'El nivel real de Ana en octubre es 5%');
  perform pg_temp.igual((select porcentaje from comisiones where solicitud_id = t10), 10.00::numeric,
    'Si el real es menor, se respeta el provisional (10%)');
  perform pg_temp.igual((select monto from comisiones where solicitud_id = t10), 800.00::numeric,
    'Y el monto no baja (800)');

  -- Trabajo 5 (Beto): faltan 6,920 y llegan el 3 de noviembre, con
  -- octubre todavía sin aprobar.
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia)
  values (t5, 'directo', 6920, '2026-11-03', 'finiquito nov');
  update pagos set estado = 'confirmado' where referencia = 'finiquito nov';

  perform pg_temp.igual((select porcentaje from comisiones where solicitud_id = t5), 5.00::numeric,
    'Nace con el nivel vigente de Beto (octubre, 5%)');
  perform pg_temp.igual((select provisional from comisiones where solicitud_id = t5), true,
    'Y marcada como provisional');

  -- Con un umbral más bajo, el cierre de octubre sube a Beto a Aliado:
  -- sus 6,000 de octubre / 3 meses = 2,000.
  update niveles set umbral_minimo = 1000 where nombre = 'Aliado';
  create or replace function hoy_mx() returns date language sql stable as $f$ select date '2026-11-05' $f$;

  perform ejecutar_preparacion_cierre(pg_temp.xg(), '2026-10-01', null);
  perform ejecutar_aprobacion_cierre(pg_temp.xg(), '2026-10-01', null);

  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), beto, '2026-11-01'), 10.00::numeric,
    'Al aprobar octubre, Beto queda en Aliado para noviembre');
  perform pg_temp.igual((select monto from comisiones where solicitud_id = t5), 1200.00::numeric,
    'Si el real es mayor, la provisional sube: 10% de 12,000');
  perform pg_temp.igual((select provisional from comisiones where solicitud_id = t5), false,
    'Y deja de ser provisional');
  perform pg_temp.igual((select count(*) from comisiones where organizacion_id = pg_temp.xg() and mes = '2026-10-01' and provisional), 0::bigint,
    'Nada de un mes aprobado queda provisional');
  -- Los niveles vuelven a ser los de producción (lo aprobado ya quedó guardado en niveles_mensuales).
  update niveles set umbral_minimo = 10000 where nombre = 'Aliado';
end;
$$;

-- @@ Efectivo
-- Un pago en efectivo no lleva archivo; sí quién lo recibió. El trabajo 6
-- (Carla) sigue abierto; el efectivo de la semilla (trabajo 7) sigue por confirmar.
do $$
declare
  t6    uuid := (select id from solicitudes where folio = 'MGP-2026-9006');
  carla uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  gaby uuid := (select id from personas where correo = 'gaby@tasa.test');
begin
  perform pg_temp.como('xchel+carla@arqosuv.com');
  execute format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, recibido_por, reportado_por)
                    values (%L, 'efectivo', 500, '2026-11-04', 'Recepción', %L)$q$, t6, carla);
  raise notice 'ok — el comisionista reporta efectivo sin comprobante';
  perform pg_temp.debe_fallar(
    format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, reportado_por)
              values (%L, 'efectivo', 500, '2026-11-04', %L)$q$, t6, carla),
    'pagos_efectivo_con_quien', 'El efectivo exige quién lo recibió');
  perform pg_temp.debe_fallar(
    format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, reportado_por)
              values (%L, 'comprobante', 500, '2026-11-04', %L)$q$, t6, carla),
    'check', 'Con comprobante sigue exigiendo el archivo');

  perform pg_temp.como('gaby@tasa.test');
  execute format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, recibido_por, reportado_por)
                    values (%L, 'efectivo', 100, '2026-11-04', 'Gaby', %L)$q$, t6, gaby);
  perform pg_temp.igual((select count(*) from pagos where via = 'efectivo' and estado = 'reportado'), 3::bigint,
    'Finanzas también registra efectivo, y todo entra por confirmar');
  perform pg_temp.sistema();
end;
$$;

-- @@ Comisionistas
do $$
declare
  diego uuid;
begin
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('Diego Prueba', 'xchel+diego@arqosuv.com', '4420000004', 'GUXD800101AB3', 'diego-prueba', null, true)$q$,
    'Solo admin_org', 'Finanzas ya no da altas directas (captura una solicitud)');
  perform pg_temp.como('xchel@arqosuv.com');
  diego := alta_comisionista('Diego Prueba', ' Xchel+Diego@arqosuv.com ', '4420000004', 'guxd800101ab3',
                             'diego-prueba', null, true);
  perform pg_temp.igual((select rol from membresias where persona_id = diego and organizacion_id = pg_temp.xg()), 'comisionista'::text,
    'admin_org da de alta un comisionista');
  perform pg_temp.igual((select correo from personas where id = diego), 'xchel+diego@arqosuv.com'::text,
    'El correo se guarda limpio y en minúsculas');
  perform pg_temp.igual((select rfc || '/' || emite_factura from comisionistas where persona_id = diego),
    'GUXD800101AB3/true'::text, 'RFC en mayúsculas y "emite factura"');
  perform pg_temp.igual((select csf_ruta is null from comisionistas where persona_id = diego), true,
    'Sin CSF, el alta directa queda con "CSF pendiente"');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('Otro', 'otro2@tasa.test', null, 'GUXD800101AB1', 'otro2', null, false)$q$,
    'dígito verificador', 'La base no acepta un RFC con el dígito verificador mal');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('Otro', 'otro2@tasa.test', null, null, 'otro2', null, false)$q$,
    'RFC es obligatorio', 'El RFC es obligatorio en el alta directa');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('Otro', 'otro2@tasa.test', null, 'GUXD800101AB1', 'otro2', null, false, false, null, null, true)$q$,
    'hace falta la CSF', 'RFC revisado a mano sin CSF no pasa');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('Otro', 'xchel+diego@arqosuv.com', null, 'GUXD800101AB3', 'otro', null, false)$q$,
    'ya está dado de alta', 'No se repite un correo');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('Otro', 'otro@tasa.test', null, 'GUXD800101AB3', 'diego-prueba', null, false)$q$,
    'slug', 'No se repite la liga');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) from resumen_comisionistas()), 4::bigint,
    'El staff ve a los 4 comisionistas en la lista');
  perform pg_temp.debe_fallar(format('select forzar_elite(%L, 20)', diego),
    'Solo admin_org', 'Finanzas no fuerza Élite');
  perform cambiar_activo_comisionista(diego, false);
  perform pg_temp.igual((select activo from resumen_comisionistas() where persona_id = diego), false,
    'Finanzas desactiva a un comisionista');

  perform pg_temp.como('xchel@arqosuv.com');
  perform forzar_elite(diego, 20);
  perform pg_temp.igual((select nivel || ' ' || porcentaje from resumen_comisionistas() where persona_id = diego),
    'Élite 20.00'::text, 'super_admin fuerza Élite al 20%');

  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from resumen_comisionistas()), 0::bigint,
    'Un comisionista no ve la lista de comisionistas');
  perform pg_temp.debe_fallar(
    $q$select alta_comisionista('X', 'x@tasa.test', null, 'GUXD800101AB3', 'x', null, false)$q$,
    'Solo admin_org', 'Un comisionista no da de alta a nadie');
  perform pg_temp.sistema();
end;
$$;

-- @@ Pendientes de comisión
-- Sigue en el 5 de noviembre (sección anterior): octubre ya está
-- aprobado. Con los cargos de las secciones previas, Ana cerró octubre
-- en −500 y Beto en +300.
do $$
declare
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto  uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  carla uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  romi  uuid := (select id from cuentas_receptoras where alias = 'ROMI');
  t10   uuid := (select id from solicitudes where folio = 'MGP-2026-9010');
begin
  perform pg_temp.igual((select monto from pendientes_comision where comisionista_id = beto and mes = '2026-10-01'),
    300.00::numeric, 'Aprobar octubre dejó el pendiente de Beto (300)');
  perform pg_temp.igual((select count(*) from pendientes_comision where comisionista_id = ana and mes = '2026-10-01'),
    0::bigint, 'Ana, con octubre en negativo, no tiene pendiente de octubre');
  perform pg_temp.igual((select sum(monto) from comisiones where comisionista_id = ana and mes = '2026-10-01'),
    0.00::numeric, 'Su octubre queda en cero');
  perform pg_temp.igual((select monto from comisiones where comisionista_id = ana and mes = '2026-11-01' and tipo = 'arrastre'),
    -500.00::numeric, 'Y el negativo entra a noviembre como arrastre');
  perform pg_temp.igual((select a.alias from comisiones c join cuentas_receptoras a on a.id = c.cuenta_receptora_id
                          where c.solicitud_id = t10 and c.tipo = 'comision'), 'Scotiabank XG'::text,
    'La comisión de un trabajo se asigna a la cuenta de ese trabajo');
  perform pg_temp.igual(vence_pago_comision(pg_temp.xg(), '2026-09-01'), date '2026-10-10',
    'Lo de septiembre vence el 10 de octubre');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select vencido from comisiones_por_pagar() where mes = '2026-06-01'), true,
    'Junio (vencía el 10 de julio) sale vencido');
  perform pg_temp.igual((select vencido from comisiones_por_pagar() where mes = '2026-10-01'), false,
    'Octubre (vence el 10 de noviembre) todavía no');
  perform pg_temp.igual((select esperando_factura from comisiones_por_pagar() where comisionista_id = ana), true,
    'Ana emite factura y no la ha subido: espera factura');
  perform pg_temp.igual((select esperando_factura from comisiones_por_pagar() where comisionista_id = beto), false,
    'Beto no emite factura: no se le espera');
  perform pg_temp.sistema();
  update ajustes set dia_limite_pago_comision = 3;
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select vencido from comisiones_por_pagar() where mes = '2026-10-01'), true,
    'Con el día límite en 3, octubre ya venció (el parámetro aplica a todos)');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from comisiones_por_pagar()), 0::bigint,
    'Un comisionista no lee la bandeja de comisiones por pagar');
  perform pg_temp.sistema();
  update ajustes set dia_limite_pago_comision = 10;

  -- Movimientos manuales: siempre con empresa.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select agregar_movimiento(%L, 'cargo', 500, null, null, 'x')$q$, carla),
    'Elige la empresa', 'Un cargo manual exige empresa');
  perform agregar_movimiento(carla, 'cargo', 500, romi, null, 'Descuento por papelería');
  perform pg_temp.igual((select monto from comisiones where comisionista_id = carla and tipo = 'cargo' and mes = '2026-11-01'),
    -500.00::numeric, 'El cargo manual cae en el mes abierto, en negativo');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format($q$select agregar_movimiento(%L, 'bono', 500, %L, null, 'x')$q$, carla, romi),
    'Solo admin_org', 'Finanzas no agrega movimientos');
  perform pg_temp.sistema();

  -- Noviembre: Beto +1,200 (trabajo 5), Carla −500, Ana −500 (arrastre).
  create or replace function hoy_mx() returns date language sql stable as $f$ select date '2026-12-05' $f$;
  perform ejecutar_preparacion_cierre(pg_temp.xg(), '2026-11-01', null);
  perform ejecutar_aprobacion_cierre(pg_temp.xg(), '2026-11-01', null);

  perform pg_temp.igual((select monto from pendientes_comision where comisionista_id = beto and mes = '2026-11-01'),
    1200.00::numeric, 'Beto tiene su pendiente de noviembre');
  perform pg_temp.igual((select count(*) from pendientes_comision where comisionista_id = carla), 0::bigint,
    'Carla, en negativo, no tiene pendiente');
  perform pg_temp.igual((select monto from comisiones where comisionista_id = carla and mes = '2026-12-01' and tipo = 'arrastre'),
    -500.00::numeric, 'Su negativo pasa a diciembre');
  perform pg_temp.igual((select monto from comisiones where comisionista_id = ana and mes = '2026-12-01' and tipo = 'arrastre'),
    -500.00::numeric, 'Un arrastre que sigue en negativo vuelve a pasar');
end;
$$;

-- @@ Pagos de comisión
-- Hoy: 5 de diciembre (lo dejó la sección anterior).
do $$
declare
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  jun  uuid := (select id from pendientes_comision where comisionista_id = ana and mes = '2026-06-01');
  oct  uuid := (select id from pendientes_comision where comisionista_id = beto and mes = '2026-10-01');
  nov  uuid := (select id from pendientes_comision where comisionista_id = beto and mes = '2026-11-01');
  efectivo uuid := (select id from origenes_pago where organizacion_id = pg_temp.xg() and nombre = 'Efectivo');
begin
  perform pg_temp.como('gaby@tasa.test');
  -- Un pago cubre todo octubre y una parte de noviembre.
  perform registrar_pago_comision(beto, '2026-12-04', efectivo, 'Recibo 7', null, 'ninguno', null,
    jsonb_build_array(jsonb_build_object('pendiente_id', oct, 'monto', 300),
                      jsonb_build_object('pendiente_id', nov, 'monto', 500)));
  perform pg_temp.igual((select pagado_en from pendientes_comision where id = oct), date '2026-12-04',
    'Octubre queda pagado con la fecha del pago que lo completó');
  perform pg_temp.igual((select bool_and(estado = 'pagada') from comisiones where comisionista_id = beto and mes = '2026-10-01'),
    true, 'Y sus comisiones quedan "pagada"');
  perform pg_temp.igual((select pagado from pendientes_comision where id = nov), 500.00::numeric,
    'Noviembre queda con un pago parcial de 500');
  perform pg_temp.igual((select monto from pagos_comision where referencia = 'Recibo 7'), 800.00::numeric,
    'El pago vale la suma de lo que cubre');
  perform pg_temp.debe_fallar(
    format($q$select registrar_pago_comision(%L, '2026-12-04', %L, null, null, 'ninguno', null,
              jsonb_build_array(jsonb_build_object('pendiente_id', %L, 'monto', 800)))$q$, beto, efectivo, nov),
    'solo tiene', 'No se paga más de lo pendiente');
  perform pg_temp.debe_fallar(
    format($q$select registrar_pago_comision(%L, '2026-12-04', %L, null, null, 'ninguno', null,
              jsonb_build_array(jsonb_build_object('pendiente_id', %L, 'monto', 100)))$q$, beto, efectivo, jun),
    'no es de este comisionista', 'Un pago no cubre pendientes de otro');
  perform pg_temp.debe_fallar(
    format($q$select registrar_pago_comision(%L, '2026-12-31', %L, null, null, 'ninguno', null,
              jsonb_build_array(jsonb_build_object('pendiente_id', %L, 'monto', 100)))$q$, beto, efectivo, nov),
    'futura', 'La fecha del pago no puede ser futura');

  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from pendientes_comision), 2::bigint, 'Beto ve solo sus 2 pendientes');
  perform pg_temp.igual((select count(*) from pagos_comision), 0::bigint,
    'Beto no lee la tabla de pagos de comisión (ahí está el origen)');
  perform pg_temp.igual((select count(*) from mis_pagos_comision()), 2::bigint,
    'Beto ve sus 2 aplicaciones de pago');
  perform pg_temp.igual(pg_get_function_result('mis_pagos_comision()'::regprocedure) like '%origen%', false,
    'Lo que el comisionista ve de un pago no trae el origen del dinero');
  perform pg_temp.debe_fallar(
    format($q$select registrar_pago_comision(%L, '2026-12-04', %L, null, null, 'ninguno', null, '[]')$q$, beto, efectivo),
    'Solo finanzas', 'Un comisionista no registra pagos de comisión');
  perform pg_temp.debe_fallar(format('select subir_factura_comision(%L, %L)', jun, pg_temp.xg() || '/' || beto || '/x.pdf'),
    'no es tuyo', 'Beto no sube factura a un pendiente ajeno');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from pendientes_comision), 1::bigint, 'Ana ve solo su pendiente');
  perform pg_temp.igual((select count(*) from mis_pagos_comision()), 1::bigint, 'Ana ve solo su pago (el de la semilla)');
  perform subir_factura_comision(jun, pg_temp.xg() || '/' || ana || '/factura-jun.pdf');
  perform pg_temp.igual((select factura_ruta from pendientes_comision where id = jun), pg_temp.xg() || '/' || ana || '/factura-jun.pdf',
    'Ana sube su factura del pendiente de junio');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select esperando_factura from comisiones_por_pagar() where pendiente_id = jun), false,
    'Con la factura subida, ya no espera factura');
  perform pg_temp.sistema();
end;
$$;

-- @@ Deshacer
-- Hoy: 5 de diciembre. Octubre y noviembre cerrados; diciembre abierto.
do $$
declare
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto  uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  carla uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  romi  uuid := (select id from cuentas_receptoras where alias = 'ROMI');
  avaluo uuid := (select id from servicios where organizacion_id = pg_temp.xg() and nombre = 'Avalúo Comercial');
  t9    uuid := (select id from solicitudes where folio = 'MGP-2026-9009');
  t2    uuid := (select id from solicitudes where cliente_nombre = 'Jorge Salinas');
  t1    uuid := (select id from solicitudes where cliente_nombre = 'Laura Méndez');
  t7    uuid := (select id from solicitudes where folio = 'MGP-2026-9007');
  s     uuid;
  p     uuid;
  mov   uuid;
  recibo uuid := (select id from pagos_comision where referencia = 'Recibo 7');
  oct   uuid := (select id from pendientes_comision where comisionista_id = beto and mes = '2026-10-01');
begin
  -- Un trabajo de Carla que se paga completo el 3 de diciembre.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre,
                           marca_id, cuenta_receptora_id, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (carla, 'tramite_directo', 'admin', avaluo, 'Calle Prueba 1', 'Cliente Deshacer',
          (select id from marcas where clave = 'MGP'), romi, 10000, 'tramite', 'entregado', now())
  returning id into s;
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (s, 'comprobante', 10000, '2026-12-03', carla || '/x.pdf', carla) returning id into p;
  update pagos set estado = 'confirmado' where id = p;
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s and tipo = 'comision'), 1::bigint,
    'Al confirmar el 100% se devenga la comisión');

  perform pg_temp.como('xchel+carla@arqosuv.com');
  perform pg_temp.debe_fallar(format('select retirar_pago(%L, %L)', p, 'me equivoqué'),
    'ya está confirmado', 'El comisionista no retira un pago ya confirmado');
  perform pg_temp.debe_fallar(format('select revertir_pago(%L, %L)', p, 'x'),
    'No existe ese pago', 'El comisionista no revierte confirmaciones');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select revertir_pago(%L, %L)', p, '  '),
    'Escribe el motivo', 'Revertir pide motivo');
  perform revertir_pago(p, 'Se confirmó el pago equivocado');
  perform pg_temp.sistema();
  perform pg_temp.igual((select estado from pagos where id = p), 'reportado'::text,
    'Revertir la confirmación regresa el pago a "reportado"');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s and tipo = 'comision'), 0::bigint,
    'Y quita la comisión que había devengado');
  perform pg_temp.igual((select pagado_en is null and estatus_publico = 'entregado' from solicitudes where id = s), true,
    'El trabajo deja de estar pagado y regresa a su estatus anterior');
  perform pg_temp.igual(
    (select count(*) from bitacora where motivo = 'Se confirmó el pago equivocado'
        and ((tabla = 'pagos' and antes->>'estado' = 'confirmado' and despues->>'estado' = 'reportado')
          or (tabla = 'comisiones' and accion = 'DELETE'))), 2::bigint,
    'La bitácora guarda el motivo con el antes y el después (pago y comisión)');

  -- Revertir un rechazo.
  update pagos set estado = 'rechazado', motivo_rechazo = 'No se ve la cuenta' where id = p;
  perform pg_temp.como('gaby@tasa.test');
  perform revertir_pago(p, 'Sí se veía la cuenta');
  perform pg_temp.sistema();
  perform pg_temp.igual((select estado || '/' || coalesce(motivo_rechazo, '-') from pagos where id = p), 'reportado/-'::text,
    'Revertir un rechazo lo regresa a "reportado" sin motivo de rechazo');
  perform pg_temp.debe_fallar(format($q$update pagos set estado = 'reportado' where id = %L$q$,
      (select id from pagos where estado = 'confirmado' limit 1)),
    'ya no cambia', 'Fuera de revertir_pago nadie regresa un pago a "reportado"');

  -- Retirar un pago reportado.
  perform pg_temp.como('xchel+carla@arqosuv.com');
  perform retirar_pago(p, 'Lo reporté dos veces');
  perform pg_temp.igual((select estado from pagos where id = p), 'retirado'::text, 'El comisionista retira su pago reportado');
  perform pg_temp.debe_fallar(format('select retirar_pago(%L, %L)', p, 'otra vez'),
    'retirado', 'Un pago retirado no se vuelve a retirar');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(
    format('select retirar_pago(%L, %L)', (select id from pagos where estado = 'reportado' and reportado_por <> ana limit 1), 'x'),
    'no lo reportaste', 'Nadie retira un pago que no reportó');

  -- Mes cerrado: no se deshace nada.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(
    format('select revertir_pago(%L, %L)', (select id from pagos where solicitud_id = t9 and estado = 'confirmado' limit 1), 'x'),
    'Mes cerrado', 'No se revierte un pago de un mes cerrado');
  perform pg_temp.debe_fallar(
    format('select anular_pago_comision(%L, %L)', (select id from pagos_comision where referencia = 'SPEI 1001'), 'x'),
    'Mes cerrado', 'No se anula un pago de comisión de un mes cerrado');
  perform pg_temp.debe_fallar(
    format('select anular_movimiento(%L, %L)', (select id from comisiones where nota = 'Descuento por papelería'), 'x'),
    'Mes cerrado', 'No se anula un cargo de un mes cerrado');

  -- Anular un pago de comisión (diciembre, abierto).
  perform pg_temp.como('gaby@tasa.test');
  perform anular_pago_comision(recibo, 'Se registró al comisionista equivocado');
  perform pg_temp.sistema();
  perform pg_temp.igual((select pagado || '/' || coalesce(pagado_en::text, '-') from pendientes_comision where id = oct),
    '0.00/-'::text, 'Anular el pago le devuelve al pendiente su saldo');
  perform pg_temp.igual((select bool_and(estado = 'devengada') from comisiones where comisionista_id = beto and mes = '2026-10-01'),
    true, 'Y sus comisiones vuelven a "devengada"');
  perform pg_temp.igual((select estado from pagos_comision where id = recibo), 'anulado'::text,
    'El pago no se borra: queda anulado');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from mis_pagos_comision()), 0::bigint, 'El comisionista ya no ve el pago anulado');

  -- Cotizaciones y solicitudes.
  perform pg_temp.debe_fallar(
    format('select anular_cotizacion(%L, %L)', (select id from cotizaciones where solicitud_id = t2 and estado = 'emitida'), 'x'),
    'No existe esa cotización', 'El comisionista no anula cotizaciones');
  perform pg_temp.como('gaby@tasa.test');
  perform anular_cotizacion((select id from cotizaciones where solicitud_id = t2 and estado = 'emitida'), 'Precio equivocado');
  perform pg_temp.sistema();
  perform pg_temp.igual((select estado || '/' || estatus_publico from solicitudes where id = t2), 'solicitada/solicitada'::text,
    'Anular la cotización regresa la solicitud a "por cotizar"');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select cancelar_mi_solicitud(%L, %L)', t1, 'x'),
    'no es tuya', 'Nadie cancela la solicitud de otro');
  perform pg_temp.debe_fallar(format('select cancelar_mi_solicitud(%L, %L)', t7, 'x'),
    'Ya se cotizó', 'Lo que ya pasó de "solicitada" no lo cancela el comisionista');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform cancelar_mi_solicitud(t1, 'El cliente ya no lo necesita');
  perform pg_temp.igual((select estado from solicitudes where id = t1), 'cancelada'::text,
    'El comisionista cancela su solicitud mientras esté "solicitada"');

  -- Bono manual en diciembre: se anula con el contrario.
  perform pg_temp.como('xchel@arqosuv.com');
  mov := agregar_movimiento(ana, 'bono', 700, romi, null, 'Bono de diciembre');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select anular_movimiento(%L, %L)', mov, 'x'),
    'Solo admin_org', 'Finanzas no anula movimientos');
  perform pg_temp.como('xchel@arqosuv.com');
  perform anular_movimiento(mov, 'Era para otra persona');
  perform pg_temp.igual((select sum(monto) from comisiones where id = mov or anula_id = mov), 0.00::numeric,
    'Anular un bono mete su contrario: los dos suman cero y ninguno se borra');
  perform pg_temp.debe_fallar(format('select anular_movimiento(%L, %L)', mov, 'x'),
    'ya estaba anulado', 'No se anula dos veces');
  perform pg_temp.sistema();
end;
$$;

-- @@ Aislamiento entre organizaciones
-- Demo Valuadores no ve ni toca nada de XG, y al revés.
do $$
declare
  demo   uuid := (select id from organizaciones where slug = 'demo');
  t_xg   uuid := (select id from solicitudes where folio = 'MGP-2026-9006');
  p_xg   uuid := (select id from pagos where estado = 'confirmado' and organizacion_id = pg_temp.xg() limit 1);
  c_xg   uuid := (select id from cotizaciones where organizacion_id = pg_temp.xg() and estado = 'aceptada' limit 1);
  pend_xg uuid := (select id from pendientes_comision where organizacion_id = pg_temp.xg() limit 1);
  ana    uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  v_demo_com uuid := (select id from personas where correo = 'xchel+demo@arqosuv.com');
  orig_demo uuid := (select id from origenes_pago where organizacion_id = (select id from organizaciones where slug = 'demo') limit 1);
begin
  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.igual((select count(*) from solicitudes), 2::bigint, 'Demo ve solo sus 2 trabajos');
  perform pg_temp.igual((select count(*) from solicitudes where organizacion_id <> demo), 0::bigint, 'Ningún trabajo de XG');
  perform pg_temp.igual((select count(*) from pagos where organizacion_id <> demo), 0::bigint, 'Ningún pago de XG');
  perform pg_temp.igual((select count(*) from comisiones where organizacion_id <> demo), 0::bigint, 'Ninguna comisión de XG');
  perform pg_temp.igual((select count(*) from cierres), 0::bigint, 'Ningún cierre de XG');
  perform pg_temp.igual((select count(*) from pendientes_comision), 0::bigint, 'Ningún pendiente de XG');
  perform pg_temp.igual((select count(*) from cuentas_receptoras), 1::bigint, 'Solo su cuenta (no ve CLABEs de XG)');
  perform pg_temp.igual((select string_agg(clave, ',') from marcas), 'DV'::text, 'Solo su marca');
  perform pg_temp.igual((select count(*) from personas), 2::bigint, 'Solo las personas de su organización');
  perform pg_temp.igual((select count(*) from alertas), 0::bigint, 'Ninguna alerta de XG');
  perform pg_temp.igual((select count(*) from bitacora where organizacion_id is distinct from demo), 0::bigint,
    'Su bitácora, no la de XG');
  perform pg_temp.igual((select string_agg(slug, ',') from organizaciones), 'demo'::text, 'Solo ve su organización');
  perform pg_temp.igual((select count(*) from resumen_comisionistas()), 1::bigint, 'Su único comisionista');
  perform pg_temp.igual((select count(*) from comisiones_por_pagar()), 0::bigint, 'Ningún pendiente ajeno por pagar');

  -- Escribir sobre XG: no pasa nada o truena.
  execute format($q$update solicitudes set cliente_nombre = 'hackeado' where id = %L$q$, t_xg);
  perform pg_temp.sistema();
  perform pg_temp.igual((select cliente_nombre from solicitudes where id = t_xg), 'Sofía Lara'::text,
    'Un update a un trabajo de XG no toca nada');
  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.debe_fallar(
    format($q$insert into pagos (solicitud_id, organizacion_id, via, monto, fecha_pago, referencia, reportado_por)
              values (%L, %L, 'directo', 1, '2026-10-01', 'x', (select id from personas where correo = 'xchel+demo-admin@arqosuv.com'))$q$,
           t_xg, pg_temp.xg()),
    'row-level security', 'No registra pagos en un trabajo de XG');
  perform pg_temp.debe_fallar(
    format($q$insert into solicitudes (organizacion_id, comisionista_id, tipo, servicio_id, inmueble_direccion, cliente_nombre)
              values (%L, %L, 'cotizacion', (select id from servicios where organizacion_id = %L limit 1), 'x', 'y')$q$,
           pg_temp.xg(), ana, pg_temp.xg()),
    'row-level security', 'No crea trabajos dentro de XG');
  perform pg_temp.debe_fallar(format('select cancelar_trabajo(%L, %L)', t_xg, 'x'), 'No existe', 'No cancela trabajos de XG');
  perform pg_temp.debe_fallar(format('select revertir_pago(%L, %L)', p_xg, 'x'), 'No existe', 'No revierte pagos de XG');
  perform pg_temp.debe_fallar(format('select aceptar_cotizacion(%L)', c_xg), 'No existe', 'No acepta cotizaciones de XG');
  perform pg_temp.debe_fallar(
    format($q$select registrar_pago_comision(%L, '2026-10-01', %L, null, null, 'ninguno', null,
              jsonb_build_array(jsonb_build_object('pendiente_id', %L, 'monto', 1)))$q$, ana, orig_demo, pend_xg),
    'no es de esta organización', 'No paga pendientes de XG');

  -- Storage: solo su carpeta dentro de su organización.
  perform pg_temp.debe_fallar(
    format($q$insert into storage.objects (bucket_id, name) values ('comprobantes', %L)$q$,
           pg_temp.xg() || '/' || (select id from personas where correo = 'xchel+demo-admin@arqosuv.com') || '/x.jpg'),
    'row-level security', 'No sube archivos a la carpeta de XG');
  execute format($q$insert into storage.objects (bucket_id, name) values ('comprobantes', %L)$q$,
                 demo || '/' || (select id from personas where correo = 'xchel+demo-admin@arqosuv.com') || '/ok.jpg');
  raise notice 'ok — sube a su propia carpeta';

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from storage.objects where name like demo || '/%'), 0::bigint,
    'Ana no ve archivos de Demo');
  perform pg_temp.igual((select count(*) from solicitudes where organizacion_id = demo), 0::bigint, 'Ana no ve trabajos de Demo');

  -- Las llaves compuestas: ni siquiera postgres mezcla organizaciones.
  perform pg_temp.sistema();
  perform pg_temp.debe_fallar(
    format($q$insert into solicitudes (organizacion_id, comisionista_id, tipo, servicio_id, inmueble_direccion, cliente_nombre)
              values (%L, %L, 'cotizacion', (select id from servicios where organizacion_id = %L limit 1), 'x', 'y')$q$,
           demo, v_demo_com, pg_temp.xg()),
    'foreign key', 'Un trabajo de Demo no puede usar un servicio de XG');
end;
$$;

-- @@ Una persona en dos organizaciones
do $$
declare
  demo uuid := (select id from organizaciones where slug = 'demo');
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
begin
  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.igual(alta_comisionista('Otra Ana', 'XCHEL+ANA@arqosuv.com', null, 'PUAA900101AB4', 'ana', null, false), ana,
    'Dar de alta un correo que ya existe reutiliza a la persona');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from mis_organizaciones()), 2::bigint, 'Ana ahora elige entre dos organizaciones');
  perform elegir_organizacion(demo);
  perform pg_temp.igual(mi_org(), demo, 'Ana cambia a Demo');
  perform pg_temp.igual((select count(*) from comisiones), 0::bigint, 'En Demo no ve sus comisiones de XG');
  perform pg_temp.igual(porcentaje_vigente(demo, ana, hoy_mx()), 12.00::numeric,
    'En Demo arranca con el piso de arranque de Demo (su segundo nivel, 12%), no con el de XG');
  perform elegir_organizacion(pg_temp.xg());
  perform pg_temp.igual((select count(*) > 0 from comisiones), true, 'De vuelta en XG ve lo suyo');

  perform pg_temp.como('xchel+demo@arqosuv.com');
  perform pg_temp.debe_fallar(format('select elegir_organizacion(%L)', pg_temp.xg()),
    'No perteneces', 'Nadie entra a una organización donde no tiene membresía');
  perform pg_temp.sistema();
end;
$$;

-- @@ Plataforma, equipo y admin de marca
do $$
declare
  demo uuid := (select id from organizaciones where slug = 'demo');
  ap73 uuid := (select id from marcas where organizacion_id = pg_temp.xg() and clave = 'AP73');
  t_mgp  uuid := (select id from solicitudes where cliente_nombre = 'Cliente Deshacer');
  nueva uuid;
begin
  -- super_plataforma entra a Demo sin ser miembro: actúa como admin_org
  -- y la bitácora lo dice.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) = (select count(*) from organizaciones where activa) from mis_organizaciones()), true,
    'La plataforma ve todas las organizaciones');
  perform elegir_organizacion(demo);
  perform pg_temp.igual(mi_rol(), 'admin_org'::text, 'En Demo actúa como admin_org');
  update ajustes set dia_limite_pago_comision = 12;
  perform pg_temp.igual(
    (select rol from bitacora where tabla = 'ajustes' and organizacion_id = demo order by id desc limit 1),
    'super_plataforma'::text, 'La bitácora registra que fue la plataforma');
  nueva := crear_organizacion('Otra Org', 'otra-org', 'OTR', 'Admin Otra', 'admin@otra.test');
  perform pg_temp.igual((select count(*) from niveles where organizacion_id = nueva), 0::bigint,
    'Desde Demo no ve los niveles de la organización nueva');
  perform elegir_organizacion(pg_temp.xg());

  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.debe_fallar($q$select crear_organizacion('X', 'x', 'XX', 'x', 'x@x.test')$q$,
    'Solo la plataforma', 'Un admin_org no da de alta organizaciones');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from niveles where organizacion_id = nueva), 5::bigint,
    'La organización nueva nace con sus niveles, ajustes y conector manual');

  -- admin_marca de AP73 en XG.
  perform pg_temp.como('xchel@arqosuv.com');
  perform alta_membresia('Admin AP73', 'verifica-ap73@tasa.test', 'admin_marca', array[ap73]);
  perform pg_temp.debe_fallar($q$select alta_membresia('X', 'x@x.test', 'admin_marca', '{}')$q$,
    'al menos una marca', 'admin_marca sin marca no se puede');
  perform pg_temp.sistema();
  insert into auth.users (id, email) values (gen_random_uuid(), 'verifica-ap73@tasa.test');

  perform pg_temp.como('verifica-ap73@tasa.test');
  perform pg_temp.igual((select bool_and(marca_id = ap73) from solicitudes), true, 'admin_marca ve solo trabajos de su marca');
  perform pg_temp.igual((select count(*) > 0 from solicitudes), true, 'Y sí los ve');
  perform pg_temp.igual((select count(*) from cierres), 0::bigint, 'Sin cierres');
  perform pg_temp.igual((select count(*) from pendientes_comision), 0::bigint, 'Sin pendientes de comisión');
  perform pg_temp.igual((select count(*) from pagos_comision), 0::bigint, 'Sin pagos de comisión');
  perform pg_temp.igual((select count(*) from bitacora), 0::bigint, 'Sin bitácora');
  perform pg_temp.igual(
    (select coalesce(bool_and(c.cuenta_receptora_id in (select id from cuentas_receptoras where marca_id = ap73)), true)
       from comisiones c),
    true, 'Comisiones solo de su marca');
  perform pg_temp.igual((select count(*) > 0 and bool_and(saldo_por_pagar is null) from resumen_comisionistas()), true,
    'Ve a los comisionistas, sin el saldo por pagar (mezcla marcas)');
  perform pg_temp.debe_fallar(format('select cambiar_estatus_manual(%L, %L)', t_mgp, 'en_revision'),
    'el admin de la marca', 'No cambia el estatus de un trabajo de otra marca');

  -- Estatus a mano (conector manual).
  perform pg_temp.como('xchel@arqosuv.com');
  perform cambiar_estatus_manual(t_mgp, 'en_revision');
  perform pg_temp.igual((select estatus_publico from solicitudes where id = t_mgp), 'en_revision'::text,
    'admin_org mueve el estatus a mano');
  perform pg_temp.igual((select count(*) from historial_estatus where solicitud_id = t_mgp and estatus_publico = 'en_revision'),
    1::bigint, 'El historial lo anota');
  perform pg_temp.debe_fallar(format('select cambiar_estatus_manual(%L, %L)', t_mgp, 'pagado'),
    'no se pone a mano', '"Pagado" no se pone a mano');
  perform activar_conector('notion');
  perform pg_temp.debe_fallar(format('select cambiar_estatus_manual(%L, %L)', t_mgp, 'entregado'),
    'lo lee el conector', 'Con conector externo el estatus no se mueve a mano');
  perform activar_conector('manual');
  perform pg_temp.sistema();
end;
$$;

-- @@ Conectores y credenciales
do $$
declare
  manual uuid := 'a0000000-0000-4000-8000-0000000000c1';
  notion uuid := 'a0000000-0000-4000-8000-0000000000c2';
begin
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select guardar_credencial_conector(%L, %L)', manual, 'x'),
    'no usa credencial', 'El conector manual no lleva credencial');
  perform guardar_credencial_conector(notion, 'secret_abc');
  perform pg_temp.igual((select credencial_guardada_en is not null from conectores where id = notion), true,
    'admin_org guarda la credencial');
  perform pg_temp.debe_fallar($q$select decrypted_secret from vault.decrypted_secrets$q$, 'permission denied',
    'Nadie con sesión lee Vault');
  perform pg_temp.debe_fallar(format('select credencial_conector(%L)', notion), 'permission denied',
    'Nadie con sesión descifra la credencial');
  perform pg_temp.debe_fallar(format($q$update conectores set credencial_id = null where id = %L$q$, notion),
    'permission denied', 'La credencial no se toca por la tabla');
  update conectores set configuracion = '{"base_de_datos": "abc", "valor_cancelado": "Cancelado"}' where id = notion;
  perform pg_temp.igual((select configuracion->>'base_de_datos' from conectores where id = notion), 'abc'::text,
    'admin_org edita la configuración');
  perform guardar_credencial_conector(notion, 'secret_nuevo');

  perform pg_temp.sistema();
  perform pg_temp.igual(credencial_conector(notion), 'secret_nuevo'::text, 'Solo el sistema la descifra, y se reemplaza');

  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.debe_fallar(format('select guardar_credencial_conector(%L, %L)', notion, 'x'),
    'No existe', 'Otra organización no toca el conector de XG');
  perform pg_temp.debe_fallar(format('select registrar_error_conector(%L, %L, %L)', notion, 'otro', 'x'),
    'Solo admin_org', 'Ni registra errores en él');

  -- Un error nunca es silencioso: estado "error" y una alerta.
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_error_conector(notion, 'propiedad_no_encontrada', 'No existe la propiedad "Etapa"');
  perform registrar_error_conector(notion, 'propiedad_no_encontrada', 'No existe la propiedad "Etapa"');
  perform pg_temp.igual((select estado from conectores where id = notion), 'error'::text, 'El conector queda en error');
  perform pg_temp.igual((select count(*) from alertas where conector_id = notion and resuelta_en is null), 1::bigint,
    'Una alerta para admin_org, sin duplicarse');
  perform registrar_sync_ok(notion);
  perform pg_temp.igual((select estado || '/' || (select count(*) from alertas where conector_id = notion and resuelta_en is null)
                           from conectores where id = notion), 'activo/0'::text,
    'El siguiente sync bueno lo deja activo y cierra la alerta');
  perform pg_temp.sistema();
end;
$$;

-- @@ Deshacer por rol y eventos del trabajo
-- Hoy: 5 de diciembre. Un trabajo de AP73 y uno de MGP pagados en diciembre.
do $$
declare
  carla uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  ap73  uuid := (select id from marcas where organizacion_id = pg_temp.xg() and clave = 'AP73');
  mgp   uuid := (select id from marcas where organizacion_id = pg_temp.xg() and clave = 'MGP');
  banregio uuid := (select id from cuentas_receptoras where organizacion_id = pg_temp.xg() and alias = 'Banregio AP73');
  romi  uuid := (select id from cuentas_receptoras where organizacion_id = pg_temp.xg() and alias = 'ROMI');
  serv  uuid := (select id from servicios where organizacion_id = pg_temp.xg() and nombre = 'Avalúo Comercial');
  s_ap73 uuid; s_mgp uuid; p_ap73 uuid; p_mgp uuid;
begin
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre,
                           marca_id, cuenta_receptora_id, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (carla, 'tramite_directo', 'admin', serv, 'Calle AP73', 'Cliente AP73', ap73, banregio, 5000,
          'tramite', 'entregado', now()) returning id into s_ap73;
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre,
                           marca_id, cuenta_receptora_id, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (carla, 'tramite_directo', 'admin', serv, 'Calle MGP', 'Cliente MGP', mgp, romi, 5000,
          'tramite', 'entregado', now()) returning id into s_mgp;
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia) values (s_ap73, 'directo', 5000, '2026-12-02', 'ap73')
  returning id into p_ap73;
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por) values (s_mgp, 'directo', 5000, '2026-12-02', 'mgp', carla)
  returning id into p_mgp;
  update pagos set estado = 'confirmado' where id in (p_ap73, p_mgp);

  perform pg_temp.como('verifica-ap73@tasa.test');
  perform pg_temp.igual((select count(*) > 0 from meses_cerrados()), true, 'admin_marca sabe qué meses están cerrados');
  perform pg_temp.debe_fallar(format('select revertir_pago(%L, %L)', p_mgp, 'x'),
    'No existe', 'admin_marca no revierte pagos de otra marca');
  perform revertir_pago(p_ap73, 'Era de otro cliente');
  perform pg_temp.igual((select estado from pagos where id = p_ap73), 'reportado'::text,
    'admin_marca revierte la confirmación de un pago de su marca');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s_ap73), 0::bigint,
    'Y la comisión que había devengado se revierte');
  perform pg_temp.igual(
    (select accion || ': ' || motivo from eventos_trabajo where solicitud_id = s_ap73),
    'revertir_confirmacion: Era de otro cliente'::text, 'El historial del trabajo anota la reversión con su motivo');
  update pagos set estado = 'confirmado' where id = p_ap73;
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s_ap73), 1::bigint,
    'Desde "por confirmar" se vuelve a confirmar y la comisión se devenga otra vez');

  perform pg_temp.como('gaby@tasa.test');
  perform revertir_pago(p_mgp, 'Confirmado por error');
  perform pg_temp.igual((select estado from pagos where id = p_mgp), 'reportado'::text, 'Finanzas revierte pagos de clientes');
  perform pg_temp.igual((select count(*) from eventos_trabajo where solicitud_id = s_mgp), 1::bigint,
    'Finanzas ve el historial del trabajo');

  perform pg_temp.como('xchel+carla@arqosuv.com');
  perform pg_temp.igual((select count(*) from eventos_trabajo), 0::bigint,
    'El comisionista no ve el historial interno de deshacer');
  perform retirar_pago(p_mgp, 'Lo reporté mal');
  perform pg_temp.sistema();
  perform pg_temp.igual((select accion from eventos_trabajo where solicitud_id = s_mgp order by creado_en desc limit 1),
    'retirar_pago'::text, 'Retirar un pago también queda en el historial del trabajo');
end;
$$;

-- @@ Cron: qué se crea en el conector externo
-- Solo lo aceptado después de activar el conector, y nunca dos veces.
do $$
declare
  notion uuid := 'a0000000-0000-4000-8000-0000000000c2';
  carla  uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  mgp    uuid := (select id from marcas where organizacion_id = pg_temp.xg() and clave = 'MGP');
  romi   uuid := (select id from cuentas_receptoras where organizacion_id = pg_temp.xg() and alias = 'ROMI');
  serv   uuid := (select id from servicios where organizacion_id = pg_temp.xg() and nombre = 'Avalúo Comercial');
  s      uuid;
begin
  perform pg_temp.como('xchel@arqosuv.com');
  perform activar_conector('notion');
  perform pg_temp.debe_fallar(format('select * from reclamar_por_crear(%L)', notion), 'permission denied',
    'Con sesión nadie reclama trámites del cron');
  perform pg_temp.sistema();

  perform pg_temp.igual((select count(*) from conectores_para_sincronizar() where id = notion), 1::bigint,
    'Notion activo y con credencial entra al cron');
  perform pg_temp.igual((select mapeo_campos->>'titulo' from conectores where id = notion), 'Projects'::text,
    'El título de la base de Trámites se llama "Projects"');

  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre,
                           marca_id, cuenta_receptora_id, monto_honorarios, monto_terceros, estado, estatus_publico, aceptada_en)
  values (carla, 'tramite_directo', 'admin', serv, 'Calle Notion 1', 'Cliente Notion', mgp, romi, 9000, 1200,
          'tramite', 'aceptada', now()) returning id into s;
  perform pg_temp.igual((select folio from solicitudes where id = s), null::text,
    'Con conector externo Tasa ya no pone folio');

  perform pg_temp.igual((select string_agg(cliente_nombre, ',') from reclamar_por_crear(notion)), 'Cliente Notion'::text,
    'Solo se reclama lo aceptado después de activar (los trabajos de prueba viejos no suben)');
  perform pg_temp.igual((select count(*) from reclamar_por_crear(notion)), 0::bigint,
    'Lo reclamado no se vuelve a reclamar mientras se crea (sin duplicados)');
  perform liberar_por_crear(notion, s);
  perform pg_temp.igual((select coalesce(servicio, '(sin tipo)') from reclamar_por_crear(notion)), '(sin tipo)'::text,
    'Sin nombre en Notion, el servicio no manda Tipo de Trámite (no crea opciones nuevas)');
  perform liberar_por_crear(notion, s);
  update servicios set nombre_notion = 'Avalúo Comercial' where id = serv;
  perform pg_temp.igual((select monto_honorarios || '/' || monto_terceros || '/' || servicio from reclamar_por_crear(notion)),
    '9000.00/1200.00/Avalúo Comercial'::text, 'Si falló, se libera y trae los datos, con el nombre en Notion del servicio');
  perform registrar_registro_externo(notion, s, 'pagina-notion-1');
  perform liberar_por_crear(notion, s);
  perform pg_temp.igual((select count(*) from reclamar_por_crear(notion)), 0::bigint,
    'Con su registro externo ya no se vuelve a crear');
  perform pg_temp.igual(registrar_lectura(notion, 'pagina-notion-1', 'MGP-2026-0700 Cliente Notion', 'En proceso', null),
    'actualizado'::text, 'Y desde ahí se lee: folio y etapa');
  perform pg_temp.igual((select folio || '/' || estatus_publico from solicitudes where id = s), 'MGP-2026-0700/en_elaboracion'::text,
    'Folio del título y etapa traducida');

  perform pg_temp.como('xchel@arqosuv.com');
  perform activar_conector('manual');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from conectores_para_sincronizar() where id = notion), 0::bigint,
    'Apagado, el cron ya no lo corre');
end;
$$;

-- @@ CLABE, términos y número de cotización
do $$
declare
  mgp  uuid := (select id from marcas where organizacion_id = pg_temp.xg() and clave = 'MGP');
  t2   uuid := (select id from solicitudes where cliente_nombre = 'Laura Méndez');
  romi uuid := (select id from cuentas_receptoras where organizacion_id = pg_temp.xg() and alias = 'ROMI');
  v    integer;
begin
  -- CLABE: el dígito de control lo revisa la base.
  perform pg_temp.igual(clabe_valida('699180600008088771'), true, 'Una CLABE real pasa el dígito de control');
  perform pg_temp.igual(clabe_valida('699180600008088772'), false, 'Con el último dígito mal, no pasa');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(
    format($q$insert into cuentas_receptoras (titular, clabe, marca_id, alias) values ('X', '000000000000000001', %L, 'Mala')$q$, mgp),
    'cuentas_clabe_valida', 'La base no acepta una CLABE con el dígito de control mal');
  perform pg_temp.igual((select count(*) from cuentas_receptoras where clabe = '000000000000000001'), 0::bigint,
    'Las cuentas de relleno sin uso ya no existen');

  -- Términos.
  update ajustes set terminos = 'Tu cuenta es personal e intransferible.';
  select terminos_version into v from ajustes;
  perform pg_temp.igual(v, 1, 'Publicar términos crea la versión 1');
  perform pg_temp.igual(debo_aceptar_terminos(), false, 'El staff no los acepta');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(debo_aceptar_terminos(), true, 'El comisionista tiene que aceptarlos');
  perform pg_temp.igual((mi_sesion()->>'debe_aceptar_terminos')::boolean, true, 'La sesión lo dice (la app lo manda a aceptar)');
  perform pg_temp.debe_fallar('select aceptar_terminos(7)', 'cambiaron', 'No se acepta una versión que no es la vigente');
  perform aceptar_terminos(1);
  perform pg_temp.igual(debo_aceptar_terminos(), false, 'Aceptados, ya no se le piden');
  perform pg_temp.como('xchel@arqosuv.com');
  update ajustes set terminos = 'Tu cuenta es personal e intransferible. Nueva cláusula.';
  perform pg_temp.igual((select count(*) from aceptaciones_terminos where version = 1), 1::bigint,
    'El staff ve quién aceptó y cuándo');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(debo_aceptar_terminos(), true, 'Si el texto cambia, hay que volver a aceptar');
  perform pg_temp.debe_fallar($q$insert into aceptaciones_terminos (persona_id, version) values (mi_persona_id(), 2)$q$,
    'permission denied', 'Nadie se marca como aceptado por la tabla');

  -- Número de cotización: AAMMDD-T#, consecutivo del día.
  perform pg_temp.sistema();
  update solicitudes set estado = 'solicitada', estatus_publico = 'solicitada' where id = t2;
  insert into cotizaciones (solicitud_id, monto_honorarios, cuenta_receptora_id, vigente_hasta)
  values (t2, 5000, romi, hoy_mx() + 30);
  perform pg_temp.igual(
    (select numero ~ ('^' || to_char(hoy_mx(), 'YYMMDD') || '-T[0-9]+$') from cotizaciones where solicitud_id = t2 and estado = 'emitida'),
    true, 'La cotización nace con número AAMMDD-T#');
  perform pg_temp.igual((select count(*) = count(distinct numero) from cotizaciones where organizacion_id = pg_temp.xg()), true,
    'Ningún número se repite');
end;
$$;

-- @@ Tasa de bienvenida, arranque y Élite que vence
-- Cada "cierre" se simula guardando el nivel que calcula la base para
-- ese mes, en orden, como lo hace la aprobación del cierre.
create function pg_temp.cerrar_nivel(p_com uuid, p_mes date) returns text language plpgsql as $$
declare
  n record;
begin
  select * into n from calcular_nivel(pg_temp.xg(), p_com, p_mes);
  insert into niveles_mensuales (organizacion_id, comisionista_id, mes, nivel_id, porcentaje, promedio, meses_considerados, motivo)
  values (pg_temp.xg(), p_com, p_mes, n.nivel_id, n.porcentaje, n.promedio, n.meses_considerados, n.motivo)
  on conflict (organizacion_id, comisionista_id, mes) do update
     set nivel_id = excluded.nivel_id, porcentaje = excluded.porcentaje, promedio = excluded.promedio,
         meses_considerados = excluded.meses_considerados, motivo = excluded.motivo;
  return to_char(p_mes, 'MM') || '=' || n.porcentaje || ' ' || n.motivo;
end;
$$;

do $$
declare
  nora  uuid;
  nico  uuid;
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  carla uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  plus  uuid := (select id from niveles where organizacion_id = pg_temp.xg() and nombre = 'Socio Plus');
  serie text;
begin
  -- Alta con bienvenida: 3 meses desde el mes del alta, en Socio Plus.
  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(pg_temp.xg());
  nora := alta_comisionista('Nora Bienvenida', 'nora@tasa.test', null, pg_temp.rfc('NOBI900101AB'), 'nora-bienvenida', null, false, true, 3);
  perform pg_temp.igual((select trato_inicial || ' ' || trato_desde || '→' || trato_hasta from comisionistas where persona_id = nora),
    'bienvenida ' || mes_de(hoy_mx()) || '→' || ((mes_de(hoy_mx()) + interval '3 months')::date - 1),
    'El alta con bienvenida guarda inicio y fin (último día del tercer mes)');
  perform pg_temp.igual((select trato_nivel_id from comisionistas where persona_id = nora), plus, 'La bienvenida es Socio Plus');
  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), nora, hoy_mx()), 15.00::numeric,
    'Desde el primer día cobra 15% (provisional, sin esperar cierre)');

  -- Alta sin bienvenida: arranque.
  nico := alta_comisionista('Nico Nuevo', 'nico@tasa.test', null, pg_temp.rfc('NINU900101AB'), 'nico-nuevo', null, false);
  perform pg_temp.igual((select trato_inicial from comisionistas where persona_id = nico), 'arranque',
    'Sin bienvenida, el alta nace con arranque');
  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), nico, hoy_mx()), 10.00::numeric,
    'El nuevo arranca en Aliado 10%, no en Enlace 5%');

  -- Finanzas no cambia la cantidad de meses: usa la de la organización.
  perform pg_temp.como('gaby@tasa.test');
  perform poner_trato_inicial(nico, 'bienvenida', 9, hoy_mx());
  perform pg_temp.igual((select trato_hasta from comisionistas where persona_id = nico),
    ((mes_de(hoy_mx()) + interval '3 months')::date - 1), 'Finanzas pide 9 meses y quedan los 3 de la organización');
  perform pg_temp.como('xchel@arqosuv.com');
  perform poner_trato_inicial(nico, 'arranque', null, hoy_mx());

  -- Las fechas se fijan para que la serie no dependa de hoy.
  perform pg_temp.sistema();
  update comisionistas set fecha_alta = '2026-06-01', trato_desde = '2026-06-01', trato_hasta = '2026-08-31'
   where persona_id = nora;
  update comisionistas set fecha_alta = '2026-09-01', trato_desde = '2026-09-01', trato_hasta = '2026-10-31'
   where persona_id = nico;

  -- 1. Bienvenida 3 meses, sin volumen: baja de a un nivel por cierre.
  select string_agg(pg_temp.cerrar_nivel(nora, m::date), ' ' order by m) into serie
    from generate_series('2026-06-01'::date, '2026-12-01', interval '1 month') m;
  perform pg_temp.igual(serie,
    '06=15.00 bienvenida 07=15.00 bienvenida 08=15.00 bienvenida 09=12.50 escalon 10=10.00 escalon 11=5.00 promedio 12=5.00 promedio',
    'Bienvenida jun–ago; luego 12.5 → 10 → su nivel real (5%), un escalón por cierre');

  -- 3. Nuevo sin bienvenida: Aliado sus 2 primeros meses, luego la escalera normal (sin escalones).
  select string_agg(pg_temp.cerrar_nivel(nico, m::date), ' ' order by m) into serie
    from generate_series('2026-09-01'::date, '2026-11-01', interval '1 month') m;
  perform pg_temp.igual(serie, '09=10.00 arranque 10=10.00 arranque 11=5.00 promedio',
    'Arranque sep–oct en 10%; en noviembre baja directo a su nivel real');

  -- 2. Volumen alto durante la bienvenida: sube de inmediato. Para que
  -- haya algo arriba de 15% se agrega un nivel de 18%.
  insert into niveles (organizacion_id, nombre, orden, umbral_minimo, porcentaje)
  values (pg_temp.xg(), 'Diamante', 9, 35000, 18.00);
  update comisionistas set trato_inicial = 'bienvenida', trato_nivel_id = plus,
         trato_desde = '2026-06-01', trato_hasta = '2026-08-31'
   where persona_id = ana and organizacion_id = pg_temp.xg();
  select string_agg(pg_temp.cerrar_nivel(ana, m::date), ' ' order by m) into serie
    from generate_series('2026-07-01'::date, '2026-10-01', interval '1 month') m;
  perform pg_temp.igual(serie, '07=18.00 promedio 08=15.00 bienvenida 09=12.50 escalon 10=10.00 escalon',
    'Ana: en julio su promedio (36,000) la sube a 18% antes de terminar la bienvenida; agosto vuelve al piso; luego escalones');
  perform pg_temp.igual(porcentaje_es_provisional(pg_temp.xg(), ana, '2026-10-15'), false, 'Con nivel del mes ya no es provisional');

  -- 4. Élite con vencimiento: manda hasta el mes del vencimiento, después vuelve el promedio.
  update comisionistas set porcentaje_forzado = 20, elite_vence = '2026-11-30'
   where persona_id = carla and organizacion_id = pg_temp.xg();
  perform pg_temp.igual((select porcentaje || ' ' || motivo from calcular_nivel(pg_temp.xg(), carla, '2026-11-01')),
    '20.00 elite', 'Élite vigente en noviembre (vence el 30)');
  perform pg_temp.igual((select motivo from calcular_nivel(pg_temp.xg(), carla, '2026-12-01')), 'promedio',
    'En diciembre el Élite ya venció: nivel por promedio');
  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), carla, '2026-11-20') = 20, true, 'Noviembre se paga al 20%');
  perform pg_temp.igual(porcentaje_vigente(pg_temp.xg(), carla, '2026-12-05') < 20, true, 'Diciembre ya no');
  perform pg_temp.igual(porcentaje_es_provisional(pg_temp.xg(), carla, '2027-03-05'), true,
    'Vencido el Élite, en un mes sin cierre la comisión vuelve a nacer provisional');

  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select forzar_elite(%L, 20, %L)', carla, '2020-01-01'), 'anterior a hoy',
    'El Élite no se pone ya vencido');
  perform pg_temp.debe_fallar(format('select forzar_elite(%L, 31)', carla), 'check',
    'El Élite tampoco pasa del tope de 30%');
  perform forzar_elite(carla, null);
  perform pg_temp.igual((select elite_vence from comisionistas where persona_id = carla), null::date,
    'Quitar el Élite borra también su vencimiento');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(mi_trato()->>'trato', 'bienvenida', 'El comisionista ve su propio trato');
  perform pg_temp.debe_fallar(format('select poner_trato_inicial(%L, %L, 3, null)', ana, 'bienvenida'), 'Solo finanzas',
    'Un comisionista no se pone la bienvenida solo');
  -- Fuera el nivel de prueba: los niveles vuelven a ser los de producción (Socio Plus es el tope automático).
  perform pg_temp.sistema();
  delete from niveles_mensuales where nivel_id in (select id from niveles where nombre = 'Diamante');
  delete from cupos_herramienta where nivel_id in (select id from niveles where nombre = 'Diamante');
  delete from niveles where nombre = 'Diamante';
end;
$$;

-- @@ Alta por solicitud
do $$
declare
  xg      uuid := pg_temp.xg();
  ana     uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  gaby    uuid := (select id from personas where correo = 'gaby@tasa.test');
  xchel   uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  v_aviso integer;
  sol     uuid;
  sol2    uuid;
  sol3    uuid;
  cap     uuid;
  nueva   uuid;
  sin_csf uuid;
  solo_curp uuid;
  n_personas bigint;
  cod_ana text := (select codigo_referido from comisionistas where persona_id = (select id from personas where correo = 'xchel+ana@arqosuv.com') and organizacion_id = 'a0000000-0000-4000-8000-000000000001');
  i       integer;
begin
  perform pg_temp.sistema();
  -- RFC: los tres de las cuentas receptoras de producción pasan.
  perform pg_temp.igual(rfc_valido('CHC2206204P2') and rfc_valido('PUSA8705253C3') and rfc_valido('GUSM840104GU9'), true,
    'RFC reales (empresa y persona) pasan el dígito verificador');
  perform pg_temp.igual(rfc_valido('GUSM840104GU8'), false, 'Con el último carácter mal, no pasa');

  update ajustes set aviso_privacidad = 'Aviso de prueba.', contacto_soporte = 'soporte@xgplataform.com' where organizacion_id = xg;
  select aviso_version into v_aviso from ajustes where organizacion_id = xg;
  perform pg_temp.igual(v_aviso > 0, true, 'Publicar el aviso le da versión');

  -- Sin sesión ----------------------------------------------------------
  perform pg_temp.como(null);
  perform pg_temp.igual((datos_alta_publica('xg')->>'aviso_version')::integer, v_aviso, 'La pantalla pública sabe qué aviso mostrar');
  perform pg_temp.igual(aviso_privacidad_publico()->>'slug', 'xg'::text, '/privacidad sin organización muestra el aviso de XG');
  perform pg_temp.debe_fallar(
    format($q$select pedir_alta('xg', 'Rita', 'rita@tasa.test', '4421112233', 'GUXD800101AB1', null, null, %s, 'ip1', true)$q$, v_aviso),
    'Revisa tu RFC. Si está bien escrito, escríbenos a soporte@xgplataform.com', 'Un RFC con el dígito mal se rechaza con mensaje claro');
  perform pg_temp.debe_fallar(
    format($q$select pedir_alta('xg', 'Rita', 'rita@tasa.test', '4421112233', 'GUX800101', null, null, %s, 'ip1', true)$q$, v_aviso),
    'formato', 'Un RFC con el formato mal se rechaza');
  perform pg_temp.debe_fallar(
    $q$select pedir_alta('xg', 'Rita', 'rita@tasa.test', '4421112233', 'GUXD800101AB3', null, null, 999, 'ip1', true)$q$,
    'aviso de privacidad cambió', 'Sin aceptar el aviso vigente no hay solicitud');

  sol := pedir_alta('xg', 'Rita Solicitud', 'Rita@tasa.test', '(442) 111-22-33', 'guxd 800101 ab3', null, cod_ana, v_aviso, 'ip1', true);
  perform pg_temp.debe_fallar('select count(*) from solicitudes_alta', 'permission denied', 'anon no lee solicitudes');
  perform pg_temp.debe_fallar(format('select aprobar_alta(%L, %L, false, false, null, false)', sol, 'x'),
    'permission denied', 'anon no aprueba');
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/' || sol || '/csf.pdf');
  perform pg_temp.debe_fallar(
    format($q$insert into storage.objects (bucket_id, name) values ('altas', %L)$q$, xg || '/' || gen_random_uuid() || '/csf.pdf'),
    'row-level security', 'anon no sube una CSF a una solicitud que no existe');
  perform confirmar_alta(sol);
  perform pg_temp.debe_fallar(
    format($q$insert into storage.objects (bucket_id, name) values ('altas', %L)$q$, xg || '/' || sol || '/csf.pdf'),
    'row-level security', 'Ni a una que ya no está subiendo');

  sol2 := pedir_alta('xg', 'Ana Repetida', 'otra.ana@tasa.test', '4421112234', 'PUAA900101AB4', null, null, v_aviso, 'ip2', true);
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/' || sol2 || '/csf.pdf');
  perform confirmar_alta(sol2);

  for i in 1..5 loop
    perform pedir_alta('xg', 'Bot ' || i, 'bot' || i || '@tasa.test', '4421112299', 'GUXD800101AB3', null, null, v_aviso, 'ip3', true);
  end loop;
  perform pg_temp.debe_fallar(
    format($q$select pedir_alta('xg', 'Bot 6', 'bot6@tasa.test', '4421112299', 'GUXD800101AB3', null, null, %s, 'ip3', true)$q$, v_aviso),
    'demasiadas solicitudes', 'Más de 5 solicitudes desde la misma IP en un día no pasan');

  perform pg_temp.sistema();
  perform pg_temp.igual(
    (select estado || ' ' || correo || ' ' || telefono || ' ' || rfc || ' ' || (referidor_id = ana) || ' ' || (aviso_version = v_aviso)
       from solicitudes_alta where id = sol),
    'pendiente rita@tasa.test 4421112233 GUXD800101AB3 true true'::text,
    'La solicitud queda pendiente, con datos limpios, su referidor y el aviso que aceptó');
  perform pg_temp.igual((select csf_ruta from solicitudes_alta where id = sol), xg || '/' || sol || '/csf.pdf',
    'Queda con su CSF');
  perform pg_temp.igual((select posible_duplicado and coincidencias[1] like 'RFC de Ana Prueba%' from solicitudes_alta where id = sol2), true,
    'El RFC de un comisionista activo la marca "posible duplicado"');

  -- Finanzas captura, no decide ----------------------------------------------
  perform pg_temp.como('gaby@tasa.test');
  cap := capturar_alta('Toño Captura', 'tono@tasa.test', '4421112235', 'GUXD800101AB1', null, null, true);
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/' || cap || '/csf.pdf');
  perform confirmar_alta(cap);
  perform pg_temp.igual(
    (select estado || ' ' || rfc_por_revisar || ' ' || (capturada_por = gaby) || ' ' || (aviso_version is null)
       from solicitudes_alta where id = cap),
    'pendiente true true true'::text, 'Finanzas captura: pendiente, "capturada por", "RFC por revisar" y sin aviso');
  perform pg_temp.igual((select count(*) from solicitudes_alta where estado = 'pendiente'), 3::bigint,
    'Finanzas ve la bandeja');
  perform pg_temp.igual((select count(*) from storage.objects where bucket_id = 'altas') > 0, true, 'Finanzas ve las CSF');
  perform pg_temp.debe_fallar(format('select aprobar_alta(%L, %L, false, false, null, true)', cap, 'tono'),
    'Solo admin_org', 'Finanzas no aprueba');
  perform pg_temp.debe_fallar(format('select rechazar_alta(%L, null)', cap), 'Solo admin_org', 'Finanzas no rechaza');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from solicitudes_alta), 0::bigint, 'Un comisionista no ve solicitudes');
  perform pg_temp.igual((select count(*) from storage.objects where bucket_id = 'altas'), 0::bigint, 'Ni las CSF');
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/' || ana || '/csf-ana.pdf');
  perform subir_mi_csf(xg || '/' || ana || '/csf-ana.pdf');
  perform pg_temp.debe_fallar(format('select subir_mi_csf(%L)', xg || '/' || gaby || '/otra.pdf'),
    'No llegó', 'Solo registra una CSF suya que sí subió');

  -- admin_org decide ------------------------------------------------------------
  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  perform pg_temp.debe_fallar(format('select aprobar_alta(%L, %L, false, false, null, false)', cap, 'tono-captura'),
    'RFC revisado a mano', 'Con el dígito mal no se aprueba sin "RFC revisado a mano"');
  perform aprobar_alta(cap, 'tono-captura', false, false, null, true);
  perform pg_temp.igual(
    (select c.rfc_revisado_a_mano and c.csf_ruta is not null from comisionistas c join personas p on p.id = c.persona_id
      where p.correo = 'tono@tasa.test' and c.organizacion_id = xg),
    true, 'admin_org lo aprueba con "RFC revisado a mano" y su CSF');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'solicitudes_alta' and accion = 'UPDATE' and persona_id = xchel
        and (despues->>'rfc_revisado_a_mano')::boolean and despues->>'rfc' = 'GUXD800101AB1'),
    1::bigint, 'Queda en bitácora quién, cuándo y qué RFC');

  nueva := aprobar_alta(sol, 'rita-solicitud', true, false, null, false);
  perform pg_temp.igual(
    (select m.rol || ' ' || (c.referido_por = ana) || ' ' || c.trato_inicial || ' ' || c.emite_factura
       from comisionistas c join membresias m on m.persona_id = c.persona_id and m.organizacion_id = c.organizacion_id
      where c.persona_id = nueva and c.organizacion_id = xg),
    'comisionista true arranque true'::text, 'Aprobar crea persona, membresía y comisionista con su referidor y su trato');
  perform pg_temp.igual((select estado || ' ' || (persona_id = nueva) || ' ' || (decidida_por = xchel) from solicitudes_alta where id = sol),
    'aprobada true true'::text, 'La solicitud queda aprobada, con quién decidió');

  select count(*) into n_personas from personas;
  perform rechazar_alta(sol2, 'Ya está dado de alta con otro correo.');
  perform pg_temp.igual((select count(*) from personas), n_personas, 'Rechazar no crea a nadie');
  perform pg_temp.igual((select estado || ' ' || motivo from solicitudes_alta where id = sol2),
    'rechazada Ya está dado de alta con otro correo.'::text, 'Queda rechazada con su motivo');
  perform pg_temp.debe_fallar(format('select aprobar_alta(%L, %L, false, false, null, false)', sol2, 'ana-repetida'),
    'ya no está pendiente', 'Una rechazada ya no se aprueba');

  -- CSF opcional y RFC o CURP (0025) ----------------------------------------------
  perform pg_temp.como(null);
  sin_csf := pedir_alta('xg', 'Sin Constancia', 'sincsf@tasa.test', '4421112240', 'GUXD800101AB3', null, null, v_aviso, 'ip4', false);
  solo_curp := pedir_alta('xg', 'Solo Curp', 'solocurp@tasa.test', '4421112241', null, 'prcu 900101 hqtrrr01', null, v_aviso, 'ip4', false);
  perform pg_temp.debe_fallar(
    format($q$select pedir_alta('xg', 'Nadie', 'nadie@tasa.test', '4421112242', null, null, null, %s, 'ip4', false)$q$, v_aviso),
    'RFC o tu CURP', 'Sin RFC ni CURP la solicitud se rechaza');
  perform pg_temp.debe_fallar(
    format($q$select pedir_alta('xg', 'Mala', 'mala@tasa.test', '4421112243', null, 'ABC123', null, %s, 'ip4', false)$q$, v_aviso),
    'CURP no tiene el formato', 'Una CURP con el formato mal se rechaza');
  perform pg_temp.sistema();
  perform pg_temp.igual((select estado || ' ' || (csf_ruta is null) from solicitudes_alta where id = sin_csf),
    'pendiente true'::text, 'Una solicitud sin CSF se acepta y queda pendiente ("CSF pendiente")');
  perform pg_temp.igual((select estado || ' ' || (rfc is null) || ' ' || curp from solicitudes_alta where id = solo_curp),
    'pendiente true PRCU900101HQTRRR01'::text, 'Con solo CURP se acepta');

  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  nueva := aprobar_alta(sin_csf, 'sin-constancia', false, false, null, false);
  perform pg_temp.igual((select csf_ruta is null from comisionistas where persona_id = nueva and organizacion_id = xg), true,
    'admin_org aprueba sin CSF: el comisionista queda con "CSF pendiente"');
  nueva := aprobar_alta(solo_curp, 'solo-curp', false, false, null, false);
  perform pg_temp.igual((select (rfc is null) || ' ' || curp from comisionistas where persona_id = nueva and organizacion_id = xg),
    'true PRCU900101HQTRRR01'::text, 'El aprobado con solo CURP queda sin RFC y con su CURP');

  -- El comisionista reemplaza su CSF desde su perfil y queda en bitácora.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/' || ana || '/csf-ana-2.pdf');
  perform subir_mi_csf(xg || '/' || ana || '/csf-ana-2.pdf');
  perform pg_temp.sistema();
  perform pg_temp.igual((select csf_ruta from comisionistas where persona_id = ana and organizacion_id = xg),
    xg || '/' || ana || '/csf-ana-2.pdf', 'El comisionista reemplaza su CSF');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'comisionistas' and accion = 'UPDATE' and persona_id = ana
        and despues->>'csf_ruta' = xg || '/' || ana || '/csf-ana-2.pdf' and antes->>'csf_ruta' = xg || '/' || ana || '/csf-ana.pdf'),
    1::bigint, 'El reemplazo queda en bitácora (antes y después)');

  -- Limpieza del cron -------------------------------------------------------------
  perform pg_temp.sistema();
  insert into solicitudes_alta (organizacion_id, nombre, correo, telefono, rfc, estado, csf_ruta, decidida_en)
  values (xg, 'Rechazada Reciente', 'reciente@tasa.test', '4421112236', 'GUXD800101AB3', 'rechazada',
          xg || '/x/csf.pdf', now() - interval '89 days')
  returning id into sol3;
  update solicitudes_alta set decidida_en = now() - interval '90 days 1 minute' where id = sol2;
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where tipo = 'rechazada' and ref = sol2), 1::bigint, 'La CSF rechazada hace 90 días se borra');
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where tipo = 'rechazada' and ref = sol3), 0::bigint, 'La de 89 días no');
  perform cerrar_limpieza_csf('rechazada', sol2, (select csf_ruta from solicitudes_alta where id = sol2));
  perform pg_temp.igual((select csf_ruta is null and csf_borrada_en is not null from solicitudes_alta where id = sol2), true,
    'La solicitud se queda, sin el archivo');
  update solicitudes_alta set creada_en = now() - interval '2 days' where ip_resumen = 'ip3';
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where tipo = 'abandonada'), 5::bigint,
    'Las que nunca subieron su CSF entran a la limpieza al día');
  perform cerrar_limpieza_csf(l.tipo, l.ref, l.ruta) from csf_por_limpiar() l where l.tipo = 'abandonada';
  perform pg_temp.igual((select count(*) from solicitudes_alta where ip_resumen = 'ip3'), 0::bigint, 'Y se borran');
end;
$$;

-- @@ Referidos: atribución
do $$
declare
  xg       uuid := pg_temp.xg();
  ana      uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto     uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  carla    uuid := (select id from personas where correo = 'xchel+carla@arqosuv.com');
  cod_ana  text;
  cod_demo text;
  v_aviso  integer;
  valida   uuid;
  invalida uuid;
  otra_org uuid;
  propia   uuid;
  nueva    uuid;
begin
  perform pg_temp.sistema();
  select codigo_referido into cod_ana from comisionistas where persona_id = ana and organizacion_id = xg;
  select c.codigo_referido into cod_demo from comisionistas c join organizaciones o on o.id = c.organizacion_id where o.slug = 'demo' limit 1;
  select aviso_version into v_aviso from ajustes where organizacion_id = xg;
  perform pg_temp.igual((select count(*) = count(distinct codigo_referido) and bool_and(codigo_referido ~ '^[A-HJ-KM-NP-Z2-9]{6}$') from comisionistas),
    true, 'Cada comisionista tiene un código de 6 caracteres, único y sin letras que se confunden');

  perform pg_temp.como(null);
  perform pg_temp.igual(invitado_por('xg', cod_ana), 'Ana Prueba'::text, 'Con un código válido, la solicitud dice quién invitó');
  perform pg_temp.igual(invitado_por('xg', 'ZZZZZZ'), null::text, 'Un código inválido no muestra a nadie');
  perform pg_temp.igual(invitado_por('xg', 'ana-prueba'), 'Ana Prueba'::text, 'La liga vieja (?ref=<slug>) sigue funcionando');
  perform pg_temp.igual(invitado_por('xg', cod_demo), null::text, 'Un código de otra organización no muestra a nadie');
  valida   := pedir_alta('xg', 'Referida Valida', 'refvalida@tasa.test', '4421112250', 'GUXD800101AB3', null, lower(cod_ana), v_aviso, 'ip5', false);
  invalida := pedir_alta('xg', 'Ref Invalido', 'refinvalido@tasa.test', '4421112251', 'GUXD800101AB3', null, 'ZZZZZZ', v_aviso, 'ip5', false);
  otra_org := pedir_alta('xg', 'Ref Otra Org', 'refotra@tasa.test', '4421112252', 'GUXD800101AB3', null, cod_demo, v_aviso, 'ip5', false);
  propia   := pedir_alta('xg', 'Ana Otra Vez', 'XCHEL+ANA@arqosuv.com', '4421112253', null, 'PRCU900101HQTRRR01', cod_ana, v_aviso, 'ip5', false);

  perform pg_temp.sistema();
  perform pg_temp.igual((select referidor_id from solicitudes_alta where id = valida), ana, 'Ref válido: guarda quién lo refirió');
  perform pg_temp.igual((select referidor_id is null and estado = 'pendiente' from solicitudes_alta where id = invalida), true,
    'Ref inválido: se ignora sin error');
  perform pg_temp.igual((select referidor_id is null and estado = 'pendiente' from solicitudes_alta where id = otra_org), true,
    'Ref de otra organización: se ignora sin error');
  perform pg_temp.igual((select referidor_id is null from solicitudes_alta where id = propia), true,
    'Auto-referido (mismo correo que el referidor): se ignora');

  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  nueva := aprobar_alta(valida, 'referida-valida', false, false, null, false);
  perform pg_temp.igual((select (referido_por = ana) || ' ' || (referido_desde = hoy_mx()) from comisionistas where persona_id = nueva and organizacion_id = xg),
    'true true'::text, 'Al aprobar, el referidor pasa al comisionista con su fecha de inicio');

  -- Corrección a mano.
  perform asignar_referidor(beto, carla, 'Llegó por WhatsApp, lo invitó Carla');
  perform pg_temp.igual((select referido_por from comisionistas where persona_id = beto and organizacion_id = xg), carla,
    'admin_org asigna "Referido por" a mano');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'comisionistas' and accion = 'UPDATE' and motivo = 'Llegó por WhatsApp, lo invitó Carla'
        and (despues->>'referido_por')::uuid = carla),
    1::bigint, 'La corrección queda en bitácora con su motivo');
  perform pg_temp.debe_fallar(format('select asignar_referidor(%L, %L, %L)', carla, beto, 'al revés'), 'ciclo',
    'No hay ciclos: si Carla refirió a Beto, Beto no refiere a Carla');
  perform pg_temp.debe_fallar(format('select asignar_referidor(%L, %L, %L)', beto, beto, 'yo mismo'), 'sí mismo',
    'Nadie se refiere a sí mismo');
  perform pg_temp.debe_fallar(format('select asignar_referidor(%L, %L, %L)', beto, ana, ''), 'motivo', 'Sin motivo no se corrige');
  perform asignar_referidor(beto, null, 'Se equivocaron');
  perform pg_temp.igual((select referido_por is null and referido_desde is null from comisionistas where persona_id = beto and organizacion_id = xg),
    true, 'Quitar el referidor borra también su fecha');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select asignar_referidor(%L, %L, %L)', beto, carla, 'x'), 'Solo admin_org',
    'Finanzas no corrige "Referido por"');
  perform pg_temp.sistema();
end;
$$;

-- @@ Referidos del equipo (solo seguimiento)
do $$
declare
  xg       uuid := pg_temp.xg();
  gaby     uuid := (select id from personas where correo = 'gaby@tasa.test');
  xchel    uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  cod_gaby text;
  cod_xchel text;
  v_aviso  integer;
  sol      uuid;
  propia   uuid;
  otra     uuid;
  nueva    uuid;
begin
  perform pg_temp.sistema();
  select codigo_referido into cod_gaby from membresias where persona_id = gaby and organizacion_id = xg;
  select codigo_referido into cod_xchel from membresias where persona_id = xchel and organizacion_id = xg;
  select aviso_version into v_aviso from ajustes where organizacion_id = xg;
  perform pg_temp.igual(cod_gaby ~ '^[A-HJ-KM-NP-Z2-9]{6}$', true, 'Finanzas (equipo) tiene su código de referido');
  perform pg_temp.igual((select codigo_referido ~ '^[A-HJ-KM-NP-Z2-9]{6}$' from membresias where persona_id = xchel and organizacion_id = xg), true,
    'admin_org también tiene código (solo seguimiento)');
  perform pg_temp.igual((select count(*) from membresias m join comisionistas c on c.codigo_referido = m.codigo_referido), 0::bigint,
    'Ningún código se repite entre equipo y comisionistas');

  perform pg_temp.como(null);
  perform pg_temp.igual(invitado_por('xg', cod_gaby), 'Gaby'::text, 'La liga del equipo dice quién invitó');
  sol    := pedir_alta('xg', 'Invitada Equipo', 'invequipo@tasa.test', '4421112260', 'GUXD800101AB3', null, cod_gaby, v_aviso, 'ip6', false);
  propia := pedir_alta('xg', 'Gaby Otra', 'gaby@tasa.test', '4421112261', 'GUXD800101AB3', null, cod_gaby, v_aviso, 'ip6', false);

  perform pg_temp.sistema();
  perform pg_temp.igual((select (referidor_id is null) || ' ' || (referidor_miembro_id = gaby) from solicitudes_alta where id = sol),
    'true true'::text, 'El referido de equipo se guarda aparte (nunca como referidor de comisionista)');
  perform pg_temp.igual((select referidor_miembro_id is null from solicitudes_alta where id = propia), true,
    'Nadie del equipo se refiere a sí mismo');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select aprobar_alta(%L, %L, false, false, null, false)', sol, 'invitada-equipo'),
    'Solo admin_org', 'Quien refirió (finanzas) no aprueba su solicitud');

  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  nueva := aprobar_alta(sol, 'invitada-equipo', false, false, null, false);
  perform pg_temp.igual(
    (select (referido_por is null) || ' ' || (referido_por_miembro = gaby) || ' ' || (referido_por_miembro_desde = hoy_mx())
       from comisionistas where persona_id = nueva and organizacion_id = xg),
    'true true true'::text, 'Al aprobar: referido_por queda vacío (sin bono) y el del equipo con su fecha');
  perform pg_temp.igual((select decidida_por_referidor from solicitudes_alta where id = sol), false,
    'admin_org que no refirió: no queda marcado');
  perform pg_temp.igual(miembro_cobra_bono(xg, gaby), false, 'Con los interruptores apagados no hay bono para el equipo');

  -- Solo con los dos interruptores (organización y persona) cobraría.
  perform pg_temp.sistema();
  update ajustes set bono_referido_equipo = true where organizacion_id = xg;
  perform pg_temp.igual(miembro_cobra_bono(xg, gaby), false, 'Encendido solo en la organización: todavía no');
  perform pg_temp.como('xchel@arqosuv.com');
  perform poner_bono_referido_miembro((select id from membresias where persona_id = gaby and organizacion_id = xg), true, 3);
  perform pg_temp.igual(miembro_cobra_bono(xg, gaby), true, 'Con los dos encendidos, sí');
  perform poner_bono_referido_miembro((select id from membresias where persona_id = gaby and organizacion_id = xg), false);
  perform pg_temp.sistema();
  update ajustes set bono_referido_equipo = false where organizacion_id = xg;

  -- admin_org que refirió: puede decidir, pero queda marcado.
  perform pg_temp.como(null);
  otra := pedir_alta('xg', 'Invitada Admin', 'invadmin@tasa.test', '4421112262', 'GUXD800101AB3', null,
                     cod_xchel, v_aviso, 'ip6', false);
  perform pg_temp.sistema();
  perform pg_temp.igual((select (referidor_miembro_id = xchel) and referidor_id is null from solicitudes_alta where id = otra), true,
    'Lo que invita admin_org se guarda como referido de equipo, nunca como de comisionista');
  perform pg_temp.como('xchel@arqosuv.com');
  perform rechazar_alta(otra, null);
  perform pg_temp.igual((select decidida_por_referidor from solicitudes_alta where id = otra), true,
    'admin_org que refirió puede decidir, pero queda marcado');

  -- Para admin_org el bono nunca aplica, aunque se enciendan los interruptores.
  perform pg_temp.sistema();
  update ajustes set bono_referido_equipo = true where organizacion_id = xg;
  update membresias set bono_referido = true, bono_referido_pct = 3 where persona_id = xchel and organizacion_id = xg;
  perform pg_temp.igual(miembro_cobra_bono(xg, xchel), false, 'admin_org nunca cobra bono de referido, con todo encendido');
  update membresias set bono_referido = false, bono_referido_pct = null where persona_id = xchel and organizacion_id = xg;
  update ajustes set bono_referido_equipo = false where organizacion_id = xg;
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, 3)',
                                     (select id from membresias where persona_id = xchel and organizacion_id = xg)),
    'no lleva bono', 'No se le puede encender el bono a admin_org');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'solicitudes_alta' and accion = 'UPDATE' and registro_id = otra::text
        and (despues->>'decidida_por_referidor')::boolean),
    1::bigint, 'La marca queda en bitácora');

  -- Reporte.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select referidos || '/' || con_trabajo_pagado || ' ' || tipo from reporte_referidos() where persona_id = gaby),
    '1/0 equipo'::text, 'El reporte cuenta los referidos del equipo y cuántos ya tienen trabajo pagado');
  perform pg_temp.igual((select count(*) > 0 from reporte_referidos() where tipo = 'comisionista'), true,
    'El reporte incluye a los comisionistas que refieren');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from reporte_referidos()), 0::bigint, 'Un comisionista no ve el reporte');
  perform pg_temp.sistema();
end;
$$;

-- @@ Limpieza de CSF: reemplazadas, abandonadas y huérfanas
do $$
declare
  xg      uuid := pg_temp.xg();
  ana     uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  vigente text;
  vieja   uuid;
  aband   uuid;
  v_aviso integer;
begin
  perform pg_temp.sistema();
  select csf_ruta into vigente from comisionistas where persona_id = ana and organizacion_id = xg;
  select id into vieja from csf_reemplazadas where persona_id = ana and ruta = xg || '/' || ana || '/csf-ana.pdf';
  perform pg_temp.igual(vieja is not null, true, 'Al reemplazar su CSF, la anterior queda registrada');

  update csf_reemplazadas set reemplazada_en = now() - interval '29 days' where id = vieja;
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where tipo = 'reemplazada' and ref = vieja), 0::bigint,
    'Reemplazada hace 29 días: se conserva');
  update csf_reemplazadas set reemplazada_en = now() - interval '30 days 1 minute' where id = vieja;
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where tipo = 'reemplazada' and ref = vieja), 1::bigint,
    'Reemplazada hace 30 días: se borra');
  perform cerrar_limpieza_csf('reemplazada', vieja, xg || '/' || ana || '/csf-ana.pdf');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'csf_reemplazadas' and registro_id = vieja::text
        and motivo = 'Limpieza: CSF reemplazada hace 30 días'),
    1::bigint, 'El borrado de la reemplazada queda en bitácora con su motivo');

  -- La vigente nunca, aunque su archivo sea viejo.
  update storage.objects set created_at = now() - interval '400 days' where bucket_id = 'altas';
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where ruta = vigente), 0::bigint,
    'La CSF vigente del comisionista nunca entra a la limpieza');
  perform pg_temp.igual((select count(*) from csf_por_limpiar() l join comisionistas c on c.csf_ruta = l.ruta), 0::bigint,
    'Ninguna CSF vigente de ningún comisionista');
  perform pg_temp.igual((select count(*) from csf_por_limpiar() l join solicitudes_alta s on s.csf_ruta = l.ruta and s.estado = 'pendiente'), 0::bigint,
    'Ninguna CSF de una solicitud pendiente');

  -- Abandonada con su archivo.
  select aviso_version into v_aviso from ajustes where organizacion_id = xg;
  perform pg_temp.como(null);
  aband := pedir_alta('xg', 'Abandonada', 'abandonada@tasa.test', '4421112270', 'GUXD800101AB3', null, null, v_aviso, 'ip7', true);
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/' || aband || '/csf.pdf');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where ref = aband), 0::bigint, 'Una subida de hoy no se toca');
  update solicitudes_alta set creada_en = now() - interval '2 days' where id = aband;
  perform pg_temp.igual((select ruta from csf_por_limpiar() where tipo = 'abandonada' and ref = aband), xg || '/' || aband || '/csf.pdf',
    'La abandonada entra con su archivo');
  perform cerrar_limpieza_csf('abandonada', aband, xg || '/' || aband || '/csf.pdf');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'solicitudes_alta' and accion = 'DELETE' and registro_id = aband::text
        and motivo like 'Limpieza: solicitud abandonada%'),
    1::bigint, 'La abandonada se borra con su entrada en bitácora');

  -- Huérfanas: un archivo viejo sin dueño sí; uno de hoy no.
  insert into storage.objects (bucket_id, name, created_at) values ('altas', xg || '/directa/sin-dueno.pdf', now() - interval '2 days');
  insert into storage.objects (bucket_id, name) values ('altas', xg || '/directa/subiendo-ahora.pdf');
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where tipo = 'huerfana' and ruta = xg || '/directa/sin-dueno.pdf'), 1::bigint,
    'Un archivo sin solicitud ni comisionista entra a la limpieza');
  perform pg_temp.igual((select count(*) from csf_por_limpiar() where ruta = xg || '/directa/subiendo-ahora.pdf'), 0::bigint,
    'Uno de hoy no (puede ser una subida en curso)');
  perform cerrar_limpieza_csf('huerfana', null, xg || '/directa/sin-dueno.pdf');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'storage.altas' and registro_id = xg || '/directa/sin-dueno.pdf' and organizacion_id = xg),
    1::bigint, 'El borrado de la huérfana queda en bitácora');
end;
$$;

-- @@ Credencial de conector: crear o actualizar
do $$
declare
  notion uuid := (select id from conectores where organizacion_id = pg_temp.xg() and tipo = 'notion');
begin
  -- Lo que dejó el reset: un secreto con el nombre del conector, sin amarrar.
  perform pg_temp.sistema();
  update conectores set credencial_id = null where id = notion;
  delete from vault.secrets where name = 'conector_' || notion;
  perform vault.create_secret('secreto_viejo_de_pruebas', 'conector_' || notion, 'quedó del reset');

  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(pg_temp.xg());
  perform guardar_credencial_conector(notion, 'ntn_primero');
  perform guardar_credencial_conector(notion, 'ntn_segundo');
  perform pg_temp.sistema();
  perform pg_temp.igual(credencial_conector(notion), 'ntn_segundo'::text,
    'Guardar dos veces el secreto del mismo conector no da error y queda el último');
  perform pg_temp.igual((select count(*) from vault.secrets where name = 'conector_' || notion), 1::bigint,
    'Sigue habiendo un solo secreto con su nombre (reusó el que quedó del reset)');
end;
$$;

-- @@ Nombre para mostrar y candado de folios
do $$
declare
  xg    uuid := pg_temp.xg();
  v_demo  uuid := (select id from organizaciones where slug = 'demo');
  gaby  uuid := (select id from personas where correo = 'gaby@tasa.test');
  v_anio smallint := extract(year from hoy_mx());
  cod   text;
  nuevo uuid;
begin
  -- Nombre para mostrar.
  perform pg_temp.sistema();
  select codigo_referido into cod from membresias where persona_id = gaby and organizacion_id = xg;
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select poner_nombre_para_mostrar(%L, %L)', gaby, 'Otra'), 'Solo admin_org',
    'Finanzas no cambia nombres para mostrar');
  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  perform poner_nombre_para_mostrar(gaby, 'Finanzas XG');
  perform pg_temp.debe_fallar(format('select poner_nombre_para_mostrar(%L, %L)', (select id from personas where correo = 'xchel+ana@arqosuv.com'), 'X'),
    'no es del equipo', 'Un comisionista no lleva nombre para mostrar');
  perform pg_temp.como(null);
  perform pg_temp.igual(invitado_por('xg', cod), 'Finanzas XG'::text, 'La liga pública dice el nombre para mostrar, no el real');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(mi_sesion()->>'nombre', 'Finanzas XG'::text, 'La sesión saluda con el nombre para mostrar');
  perform pg_temp.igual((select nombre from reporte_referidos() where persona_id = gaby), 'Finanzas XG'::text,
    'El reporte de referidos usa el nombre para mostrar');
  perform pg_temp.como('xchel@arqosuv.com');
  perform poner_nombre_para_mostrar(gaby, '');
  perform pg_temp.como(null);
  perform pg_temp.igual(invitado_por('xg', cod), 'Gaby'::text, 'Vacío: vuelve al nombre de siempre');

  -- Candado de folios (conector manual): Demo con un prefijo que todavía no tiene folios este año.
  perform pg_temp.sistema();
  update organizaciones set prefijo_folio = 'NUEVO' where id = v_demo;
  delete from folios_contador where organizacion_id = v_demo and anio = v_anio;
  perform set_config('tasa.org', v_demo::text, true);
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, creado_por)
  select comisionista_id, tipo, origen, servicio_id, 'Calle Candado 1', 'Cliente Candado', marca_id,
         cuenta_receptora_id, 1000, 'solicitada', 'solicitada', creado_por
    from solicitudes where organizacion_id = v_demo limit 1
  returning id into nuevo;
  perform pg_temp.debe_fallar(format($q$update solicitudes set estado = 'tramite', estatus_publico = 'aceptada', aceptada_en = now() where id = %L$q$, nuevo),
    'captura en Ajustes', 'Con el contador en cero y sin el último folio real, no se acepta un trabajo');

  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.debe_fallar(format('select fijar_ultimo_folio(%s::smallint, -1)', v_anio), 'de 0 a 9999', 'El último folio no puede ser negativo');
  perform fijar_ultimo_folio(v_anio, 41);
  perform pg_temp.igual(ultimo_folio(v_anio), 41, 'admin_org captura el último folio real');
  perform pg_temp.sistema();
  perform set_config('tasa.org', v_demo::text, true);
  update solicitudes set estado = 'tramite', estatus_publico = 'aceptada', aceptada_en = now() where id = nuevo;
  perform pg_temp.igual((select folio from solicitudes where id = nuevo), 'NUEVO-' || v_anio || '-0042',
    'Con el último folio capturado, el siguiente continúa el consecutivo real');
  perform pg_temp.sistema();
  update organizaciones set prefijo_folio = 'DEMO' where id = v_demo;
end;
$$;

-- @@ Notion: cada Etapa, cancelar y páginas borradas
do $$
declare
  notion  uuid := pg_temp.notion_xg();
  base    solicitudes%rowtype;
  t       uuid;
  e       record;
  dinero  uuid;
  tasa    uuid;
  borrada uuid;
begin
  perform pg_temp.sistema();
  select * into base from solicitudes where organizacion_id = pg_temp.xg() and comisionista_id is not null limit 1;

  -- Cada Etapa real de Notion contra su estatus público.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, folio, externo_id, aceptada_en, creado_por)
  values (base.comisionista_id, 'tramite_directo', 'admin', base.servicio_id, 'Calle Etapas 1', 'Cliente Etapas', base.marca_id,
          base.cuenta_receptora_id, 1000, 'tramite', 'aceptada', 'MGP-2026-7001', 'prueba-etapas', now(), base.creado_por)
  returning id into t;
  for e in select * from (values
      ('Por asignar', 'aceptada'), ('En espera de cliente', 'aceptada'), ('En proceso', 'en_elaboracion'),
      ('En revisión', 'en_revision'), ('Listo para entregar', 'en_revision'), ('Entregado', 'entregado'),
      ('Cerrado', 'entregado')) as v(etapa, estatus)
  loop
    perform registrar_lectura(notion, 'prueba-etapas', 'MGP-2026-7001 Cliente Etapas', e.etapa, null);
    perform pg_temp.igual((select estatus_publico from solicitudes where id = t), e.estatus,
      'Etapa "' || e.etapa || '" → ' || e.estatus);
  end loop;

  -- Regla 1: "Cancelado" sin dinero cancela, con bitácora.
  perform registrar_lectura(notion, 'prueba-etapas', 'MGP-2026-7001 Cliente Etapas', 'Cancelado', null);
  perform pg_temp.igual((select estado || ' ' || estatus_publico || ' ' || motivo_cancelacion from solicitudes where id = t),
    'cancelada cancelada Cancelado desde Notion'::text, 'Etapa "Cancelado" → Tasa cancela el trabajo para todos');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'solicitudes' and registro_id = t::text and motivo = 'Cancelado desde Notion'
        and despues->>'estado' = 'cancelada'),
    1::bigint, 'Con bitácora "Cancelado desde Notion"');
  perform registrar_lectura(notion, 'prueba-etapas', 'MGP-2026-7001 Cliente Etapas', 'En proceso', null);
  perform pg_temp.igual((select estado || ' ' || estatus_publico from solicitudes where id = t), 'cancelada cancelada'::text,
    'Una lectura posterior nunca revive un trabajo cancelado');

  -- Regla 1 con dinero: se cancela, no se borra nada y alerta a admin_org.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, folio, externo_id, aceptada_en, creado_por)
  values (base.comisionista_id, 'tramite_directo', 'admin', base.servicio_id, 'Calle Dinero 1', 'Cliente Dinero', base.marca_id,
          base.cuenta_receptora_id, 1000, 'tramite', 'en_elaboracion', 'MGP-2026-7002', 'prueba-dinero', now(), base.creado_por)
  returning id into dinero;
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (dinero, 'comprobante', 500, hoy_mx(), pg_temp.xg() || '/x/dinero.pdf', base.comisionista_id);
  perform pg_temp.igual(registrar_lectura(notion, 'prueba-dinero', 'MGP-2026-7002 Cliente Dinero', 'Cancelado', null), 'alerta'::text,
    'Con pagos: se cancela y queda alerta');
  perform pg_temp.igual((select estado from solicitudes where id = dinero), 'cancelada'::text, 'El trabajo con pagos también se cancela');
  perform pg_temp.igual((select count(*) from pagos where solicitud_id = dinero), 1::bigint, 'No se borra ningún pago');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = dinero and tipo = 'cancelado_externo' and resuelta_en is null
                            and mensaje like '%con pagos o comisión%'), 1::bigint, 'La alerta le dice a admin_org que revise los ajustes');

  -- Regla 2: cancelar en Tasa → escribir "Cancelado" en Notion.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, folio, externo_id, estatus_externo, aceptada_en, creado_por)
  values (base.comisionista_id, 'tramite_directo', 'admin', base.servicio_id, 'Calle Tasa 1', 'Cliente Tasa', base.marca_id,
          base.cuenta_receptora_id, 1000, 'tramite', 'en_elaboracion', 'MGP-2026-7003', 'prueba-tasa', 'En proceso', now(), base.creado_por)
  returning id into tasa;
  perform pg_temp.igual((select count(*) from por_cancelar_afuera(notion) where solicitud_id = tasa), 0::bigint,
    'Un trabajo vivo no se manda a cancelar afuera');
  perform cancelar_trabajo(tasa, 'El cliente ya no quiere');
  perform pg_temp.igual((select etapa from por_cancelar_afuera(notion) where solicitud_id = tasa), 'Cancelado'::text,
    'Cancelado en Tasa → el cron escribe Etapa "Cancelado" en Notion');
  perform registrar_cancelado_afuera(notion, tasa);
  perform pg_temp.igual((select count(*) from por_cancelar_afuera(notion) where solicitud_id = tasa), 0::bigint,
    'Ya escrito, no se vuelve a mandar');
  perform registrar_lectura(notion, 'prueba-tasa', 'MGP-2026-7003 Cliente Tasa', 'En proceso', null);
  perform pg_temp.igual((select estado from solicitudes where id = tasa), 'cancelada'::text,
    'La sincronización nunca lo revive');

  -- Regla 3: página borrada o archivada.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, folio, externo_id, estatus_externo, aceptada_en, creado_por)
  values (base.comisionista_id, 'tramite_directo', 'admin', base.servicio_id, 'Calle Borrada 1', 'Cliente Borrada', base.marca_id,
          base.cuenta_receptora_id, 1000, 'tramite', 'en_revision', 'MGP-2026-7004', 'prueba-borrada', 'En revisión', now(), base.creado_por)
  returning id into borrada;
  perform pg_temp.igual((select count(*) from por_revisar_afuera(notion) where solicitud_id = borrada), 1::bigint,
    'Un trabajo vivo con página entra a la revisión de existencia');
  perform registrar_revision_externa(notion, borrada, true);
  perform pg_temp.igual((select count(*) from por_revisar_afuera(notion) where solicitud_id = borrada), 0::bigint,
    'Revisado, no se vuelve a revisar en una hora');
  update solicitudes set externo_revisado_en = now() - interval '2 hours' where id = borrada;
  perform registrar_revision_externa(notion, borrada, false);
  perform pg_temp.igual((select estado || ' ' || estatus_publico || ' ' || (externo_baja_en is not null) from solicitudes where id = borrada),
    'tramite en_revision true'::text, 'Página borrada: Tasa no cambia el estatus y deja de sincronizar');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = borrada and tipo = 'externo_borrado' and resuelta_en is null
                            and mensaje like 'La página de Notion ya no existe%'), 1::bigint, 'Alerta a admin_org: "la página ya no existe"');
  perform pg_temp.igual(registrar_lectura(notion, 'prueba-borrada', 'MGP-2026-7004 Cliente Borrada', 'Entregado', null), 'sin_cambios'::text,
    'Una lectura de esa página ya no se aplica');
  perform pg_temp.igual((select count(*) from por_revisar_afuera(notion) where solicitud_id = borrada)
                        + (select count(*) from por_cancelar_afuera(notion) where solicitud_id = borrada), 0::bigint,
    'Y ya no entra a ninguna revisión');
end;
$$;

-- @@ Bono de equipo: % y vigencia
do $$
declare
  xg    uuid := pg_temp.xg();
  gaby  uuid := (select id from personas where correo = 'gaby@tasa.test');
  xchel uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  m     uuid;
  r     record;
  previos bigint;
begin
  perform pg_temp.sistema();
  select id into m from membresias where persona_id = gaby and organizacion_id = xg;
  update ajustes set bono_referido_equipo = true where organizacion_id = xg;
  select count(*) into previos from bitacora where tabla = 'membresias' and registro_id = m::text and motivo = 'Bono de referido del equipo';

  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  perform poner_bono_referido_miembro(m, true, 3.25, hoy_mx() + 30);
  perform pg_temp.igual((select bono_referido || ' ' || bono_referido_pct || ' ' || (bono_referido_hasta = hoy_mx() + 30) from membresias where id = m),
    'true 3.25 true'::text, 'admin_org da bono con % fijo (dos decimales) y "vigente hasta"');
  perform pg_temp.igual(miembro_cobra_bono(xg, gaby), true, 'Vigente: cobra');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'membresias' and registro_id = m::text and persona_id = xchel
        and motivo = 'Bono de referido del equipo' and antes->>'bono_referido_pct' is null
        and despues->>'bono_referido_pct' is not null
        and (despues->>'bono_referido_pct')::numeric = 3.25 and (despues->>'bono_referido')::boolean),
    1::bigint, 'Bitácora con antes/después y quién lo hizo');

  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, 5.01, null)', m), 'de 0 a 5', 'Más de 5% no');
  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, -1, null)', m), 'de 0 a 5', 'Negativo no');
  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, 2.555, null)', m), 'de 0 a 5', 'Más de dos decimales no');
  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, 2, %L)', m, hoy_mx() - 1), 'ya pasó',
    'Una fecha nueva en el pasado no');

  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, null, null)', m), 'para activarlo',
    'Para el equipo el % es obligatorio: sin % no se guarda (no hay escala)');
  perform pg_temp.sistema();
  perform pg_temp.debe_fallar(format('update membresias set bono_referido_pct = null where id = %L', m), 'membresias_bono_con_porcentaje',
    'Ni por fuera de la función');
  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  perform poner_bono_referido_miembro(m, true, 3.25, null);
  perform pg_temp.igual((select bono_referido_hasta is null from membresias where id = m), true, 'Sin fecha = sin vencimiento');
  perform pg_temp.igual(
    (select count(*) from bitacora where tabla = 'membresias' and registro_id = m::text and motivo = 'Bono de referido del equipo'),
    previos + 2, 'Cada cambio deja su renglón');

  -- Lo que ve el miembro en su tarjeta.
  perform poner_bono_referido_miembro(m, true, 4, null);
  perform pg_temp.como('gaby@tasa.test');
  select * into r from mi_bono_referido();
  perform pg_temp.igual(r.cobra || ' ' || r.pct, 'true 4.00'::text, 'El miembro ve su propio %');
  perform pg_temp.debe_fallar(format('select poner_bono_referido_miembro(%L, true, 5, null)', m), 'Solo admin_org',
    'Finanzas no lo cambia');
  perform pg_temp.igual((select bono_referido_pct from membresias where id = m), 4.00::numeric(4,2), 'Finanzas sí lo lee');

  -- Vencido: ya no cobra, y se puede editar el % sin tocar la fecha vieja.
  perform pg_temp.sistema();
  update membresias set bono_referido_hasta = hoy_mx() - 1 where id = m;
  perform pg_temp.igual(miembro_cobra_bono(xg, gaby), false, 'Pasada la fecha ya no cobra');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select cobra from mi_bono_referido()), false, 'Y su tarjeta ya no muestra el bono');
  perform pg_temp.como('xchel@arqosuv.com');
  perform elegir_organizacion(xg);
  perform poner_bono_referido_miembro(m, true, 2.5, hoy_mx() - 1);
  perform pg_temp.igual((select bono_referido_pct from membresias where id = m), 2.50::numeric(4,2),
    'Cambiar el % con la fecha vencida que ya tenía sí se puede');

  perform pg_temp.sistema();
  update membresias set bono_referido = false, bono_referido_pct = null, bono_referido_hasta = null where id = m;
  update ajustes set bono_referido_equipo = false where organizacion_id = xg;
end;
$$;

-- @@ Liga de clientes
do $$
declare
  xg      uuid := pg_temp.xg();
  ana     uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  gaby    uuid := (select id from personas where correo = 'gaby@tasa.test');
  xchel   uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  cod_ana text;  cod_gaby text;  cod_xchel text;
  serv    uuid;
  v_aviso integer;
  datos   jsonb;
  r       record;
  s_ana   uuid;  s_gaby uuid;  s_xchel uuid;  s_inac uuid;  tok uuid;
  i       integer;
begin
  perform pg_temp.sistema();
  select codigo_referido into cod_ana from comisionistas where persona_id = ana and organizacion_id = xg;
  select codigo_referido into cod_gaby from membresias where persona_id = gaby and organizacion_id = xg;
  select codigo_referido into cod_xchel from membresias where persona_id = xchel and organizacion_id = xg;
  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;
  select aviso_version into v_aviso from ajustes where organizacion_id = xg;
  if coalesce(v_aviso, 0) = 0 then
    update ajustes set aviso_privacidad = 'Aviso de prueba' where organizacion_id = xg;
    select aviso_version into v_aviso from ajustes where organizacion_id = xg;
  end if;

  -- La página pública: solo el nombre para mostrar, nunca correo ni teléfono.
  perform pg_temp.como(null);
  datos := datos_liga_cliente('xg', lower(cod_ana));
  perform pg_temp.igual(datos->>'con', 'Ana Prueba'::text, 'Liga válida: "Solicitud con <nombre para mostrar>"');
  perform pg_temp.igual(datos::text like '%@%' or datos::text like '%4420000001%', false, 'Sin correo ni teléfono del dueño en la página');
  perform pg_temp.igual(jsonb_array_length(datos->'servicios') > 0, true, 'Trae los servicios de Catálogos');
  perform pg_temp.igual(datos_liga_cliente('xg', 'ZZZZZZ'), null::jsonb, 'Código inválido: liga no válida');
  perform pg_temp.igual(datos_liga_cliente('no-existe', cod_ana), null::jsonb, 'Organización inválida: liga no válida');
  perform pg_temp.debe_fallar(format($q$select * from pedir_por_liga('xg', 'ZZZZZZ', 'Cliente', '4421234567', null, %L, false,
    'Calle 1', 'casa', null, null, %s, 'ipx', 0)$q$, serv, v_aviso), 'no es válida', 'Pedir con un código inválido no entra');

  -- Liga de comisionista: suya, con comisión normal.
  select solicitud into s_ana from pedir_por_liga('xg', cod_ana, 'Cliente Ana', '+52 442 123 4567', 'cliente@correo.test', serv, false,
    'Calle Liga 1, Querétaro', 'casa', '14 01 001', 'Urge', v_aviso, 'ip-liga-1', 0);
  perform pg_temp.sistema();
  perform pg_temp.igual(
    (select (comisionista_id = ana) || ' ' || (liga_de = ana) || ' ' || origen || ' ' || estado || ' ' || tipo || ' ' || cliente_telefono
            || ' ' || (inmueble_descripcion = E'Tipo: Casa\nUrge') || ' ' || liga_sin_dueno
       from solicitudes where id = s_ana),
    'true true liga_cliente solicitada cotizacion 4421234567 true false'::text,
    'Liga de comisionista: entra a por cotizar, atribuida a él, con teléfono normalizado');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'solicitudes' and registro_id = s_ana::text and motivo = 'Liga de cliente'),
    1::bigint, 'Con bitácora "Liga de cliente"');

  -- Liga del equipo y de admin_org: solo seguimiento, sin comisionista.
  perform pg_temp.como(null);
  select solicitud into s_gaby from pedir_por_liga('xg', cod_gaby, 'Cliente Gaby', '4421234568', null, serv, true,
    'Calle Liga 2', 'terreno', null, null, v_aviso, 'ip-liga-2', 0);
  select solicitud into s_xchel from pedir_por_liga('xg', cod_xchel, 'Cliente Xchel', '4421234569', null, serv, false,
    'Calle Liga 3', 'departamento', null, null, v_aviso, 'ip-liga-3', 0);
  perform pg_temp.sistema();
  perform pg_temp.igual((select (comisionista_id is null) || ' ' || (liga_de = gaby) || ' ' || tipo || ' ' || estado || ' ' || quiere_tramite
                           from solicitudes where id = s_gaby),
    'true true cotizacion solicitada true'::text,
    'Liga del equipo: sin comisionista (solo seguimiento); "Quiero el trámite" entra como cotización marcada');
  perform pg_temp.igual((select count(*) from reclamar_por_crear(pg_temp.notion_xg(), 100) where solicitud_id in (s_gaby, s_ana, s_xchel)),
    0::bigint, 'Nada de la liga crea páginas en Notion antes de aceptarse la cotización');
  perform pg_temp.debe_fallar(format($q$update solicitudes set quiere_tramite = true where id = (select id from solicitudes where origen = 'portal' limit 1)$q$),
    'solicitudes_quiere_tramite_de_liga', 'La marca solo existe en solicitudes de liga');
  perform pg_temp.igual((select (comisionista_id is null) and liga_de = xchel from solicitudes where id = s_xchel), true,
    'Liga de admin_org: sin comisionista');

  -- Al pagarse: comisión solo si hay comisionista.
  update solicitudes set monto_honorarios = 1000, estado = 'tramite', estatus_publico = 'aceptada', aceptada_en = now()
   where id in (s_ana, s_gaby);
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (s_ana, 'comprobante', 1000, hoy_mx(), xg || '/x/liga1.pdf', ana),
         (s_gaby, 'comprobante', 1000, hoy_mx(), xg || '/x/liga2.pdf', xchel);
  update pagos set estado = 'confirmado' where solicitud_id in (s_ana, s_gaby);
  perform liquidar_si_completo(s_ana);
  perform liquidar_si_completo(s_gaby);
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s_ana), 1::bigint, 'Comisionista: genera comisión normal');
  perform pg_temp.igual((select (pagado_en is not null) || ' ' || (select count(*) from comisiones where solicitud_id = s_gaby)
                           from solicitudes where id = s_gaby), 'true 0'::text, 'Equipo: se paga el trabajo, sin comisión');

  -- Nadie fuera de liga queda sin comisionista.
  perform pg_temp.debe_fallar(format($q$update solicitudes set comisionista_id = null where id = %L$q$,
    (select id from solicitudes where origen = 'portal' limit 1)), 'solicitudes_con_dueno', 'Una solicitud del portal sigue exigiendo comisionista');

  -- Liga de alguien inactivo: llega igual, a la organización, con alerta.
  update membresias set activa = false where persona_id = ana and organizacion_id = xg;
  select to_jsonb(nombre) into datos from organizaciones where id = xg;
  perform pg_temp.como(null);
  perform pg_temp.igual(datos_liga_cliente('xg', cod_ana)->>'con', datos->>0,
    'Liga de inactivo: la página dice la organización');
  select solicitud into s_inac from pedir_por_liga('xg', cod_ana, 'Cliente Inactivo', '4421234570', null, serv, false,
    'Calle Liga 4', 'otro', null, null, v_aviso, 'ip-liga-4', 0);
  perform pg_temp.sistema();
  update membresias set activa = true where persona_id = ana and organizacion_id = xg;
  perform pg_temp.igual((select (comisionista_id is null) || ' ' || liga_sin_dueno from solicitudes where id = s_inac), 'true true'::text,
    'Liga de inactivo: atribuida a la organización, sin comisión');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s_inac and tipo = 'liga_inactiva' and resuelta_en is null),
    1::bigint, 'Con alerta a admin_org');

  -- Validaciones.
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar(format($q$select * from pedir_por_liga('xg', %L, 'Cliente', '442123', null, %L, false,
    'Calle 1', 'casa', null, null, %s, 'ipv', 0)$q$, cod_ana, serv, v_aviso), '10 dígitos', 'Teléfono obligatorio a 10 dígitos');
  perform pg_temp.debe_fallar(format($q$select * from pedir_por_liga('xg', %L, 'Cliente', '4421112222', 'no-es-correo', %L, false,
    'Calle 1', 'casa', null, null, %s, 'ipv', 0)$q$, cod_ana, serv, v_aviso), 'correo', 'Correo opcional, pero válido');
  perform pg_temp.debe_fallar(format($q$select * from pedir_por_liga('xg', %L, 'Cliente', '4421112222', null, %L, false,
    'Calle 1', 'casa', null, null, %s, 'ipv', 0)$q$, cod_ana, serv, v_aviso + 1), 'aviso de privacidad', 'Exige aceptar el aviso vigente');
  perform pg_temp.debe_fallar(format($q$select * from pedir_por_liga('xg', %L, 'Cliente', '4421112222', null, %L, false,
    'Calle 1', 'castillo', null, null, %s, 'ipv', 0)$q$, cod_ana, serv, v_aviso), 'tipo de inmueble', 'Tipo de inmueble de la lista');

  -- Antispam: 10 por teléfono y 20 por conexión al día (Ajustes), sin límite con sesión.
  perform pg_temp.sistema();
  perform pg_temp.igual((select liga_max_por_telefono || ' ' || liga_max_por_conexion from ajustes where organizacion_id = xg), '10 20'::text,
    'Límites por omisión: 10 por teléfono y 20 por conexión');
  perform pg_temp.como(null);
  for i in 1..10 loop
    perform pedir_por_liga('xg', cod_ana, 'Spam Tel', '4429990000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-tel-' || i, 0);
  end loop;
  select * into r from pedir_por_liga('xg', cod_ana, 'Spam Tel', '4429990000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-tel-99', 0);
  perform pg_temp.igual((r.solicitud is null) || ' ' || (r.bloqueo like 'Ya recibimos 10 solicitudes hoy con este teléfono. Para continuar, comunícate con Ana%'),
    'true true'::text, 'El 11° del mismo teléfono se bloquea con mensaje claro y a quién contactar');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'liga_limite' and codigo = '4429990000' and resuelta_en is null),
    1::bigint, 'Y queda una alerta para admin (la función ya no truena, así la alerta no se pierde)');
  perform pg_temp.como(null);
  perform pedir_por_liga('xg', cod_ana, 'Spam Tel', '4429990000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-tel-98', 0);
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'liga_limite' and codigo = '4429990000'), 1::bigint,
    'Una sola alerta abierta por teléfono');
  -- Liberar el teléfono: admin o finanzas, desde la alerta.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select liberar_telefono_liga(%L)',
    (select id from alertas where tipo = 'liga_limite' and codigo = '4429990000')), 'Solo administración', 'El comisionista no libera');
  perform pg_temp.como('gaby@tasa.test');
  perform liberar_telefono_liga((select id from alertas where tipo = 'liga_limite' and codigo = '4429990000'));
  perform pg_temp.como(null);
  select * into r from pedir_por_liga('xg', cod_ana, 'Spam Tel', '4429990000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-tel-97', 0);
  perform pg_temp.igual(r.solicitud is not null, true, 'Liberado: el teléfono vuelve a entrar');
  -- Por conexión.
  for i in 1..20 loop
    perform pedir_por_liga('xg', cod_ana, 'Spam IP', '4428' || lpad(i::text, 6, '0'), null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-spam', 0);
  end loop;
  select * into r from pedir_por_liga('xg', cod_ana, 'Spam IP', '4428999999', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-spam', 0);
  perform pg_temp.igual(r.bloqueo like 'Llegaron muchas solicitudes desde esta conexión hoy.%', true, 'Límite por conexión (20)');
  -- Editables en Ajustes.
  perform pg_temp.sistema();
  update ajustes set liga_max_por_telefono = 2 where organizacion_id = xg;
  perform pg_temp.como(null);
  perform pedir_por_liga('xg', cod_ana, 'Tel Dos', '4427770000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-dos-1', 0);
  perform pedir_por_liga('xg', cod_ana, 'Tel Dos', '4427770000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-dos-2', 0);
  select * into r from pedir_por_liga('xg', cod_ana, 'Tel Dos', '4427770000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-dos-3', 0);
  perform pg_temp.igual(r.bloqueo like 'Ya recibimos 2 solicitudes%', true, 'El límite se cambia en Ajustes');
  -- Con sesión no hay límite.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  select * into r from pedir_por_liga('xg', cod_ana, 'Tel Dos', '4427770000', null, serv, false, 'Calle', 'casa', null, null, v_aviso, 'ip-dos-4', 0);
  perform pg_temp.igual(r.solicitud is not null, true, 'Con sesión (quien prueba su liga) no hay límite');
  perform pg_temp.sistema();
  update ajustes set liga_max_por_telefono = 10 where organizacion_id = xg;
  perform pg_temp.como(null);

  -- Adjuntos: solo con el token, recién creada y hasta 3.
  select solicitud, token into s_inac, tok from pedir_por_liga('xg', cod_gaby, 'Cliente Archivos', '4421234571', null, serv, false,
    'Calle Liga 5', 'casa', null, null, v_aviso, 'ip-liga-5', 2);
  perform pg_temp.igual(cliente_admite_adjunto(xg || '/' || s_inac || '/' || tok || '/escritura.pdf'), true, 'Con su token se puede subir');
  perform pg_temp.igual(cliente_admite_adjunto(xg || '/' || s_inac || '/' || gen_random_uuid() || '/escritura.pdf'), false, 'Con otro token no');
  perform pg_temp.igual(cliente_admite_adjunto(xg || '/' || s_ana || '/' || tok || '/escritura.pdf'), false, 'A otra solicitud no');
  perform pg_temp.sistema();
  insert into storage.objects (bucket_id, name) select 'clientes', xg || '/' || s_inac || '/' || tok || '/a' || g || '.pdf' from generate_series(1, 3) g;
  perform pg_temp.igual(cliente_admite_adjunto(xg || '/' || s_inac || '/' || tok || '/cuarto.pdf'), false, 'Hasta 3 archivos');
  delete from storage.objects where name like xg || '/' || s_inac || '/%';
  update solicitudes set adjuntos_hasta = now() - interval '1 minute' where id = s_inac;
  perform pg_temp.igual(cliente_admite_adjunto(xg || '/' || s_inac || '/' || tok || '/tarde.pdf'), false, 'Pasados 30 minutos ya no');

  -- Avisos: el dueño ve lo de su liga; los datos del correo solo para el servidor.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) from mis_solicitudes_de_liga() where id = s_gaby), 1::bigint,
    'El miembro del equipo ve "Tu cliente <nombre> pidió <servicio>"');
  perform pg_temp.igual((select count(*) from mis_solicitudes_de_liga() where id = s_ana), 0::bigint, 'Y no la de otros');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) > 0 and bool_and(true) from mis_solicitudes_de_liga()), true, 'El comisionista ve las de su liga (las 10 más recientes)');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar(format('select * from datos_aviso_liga(%L)', s_ana), 'permission denied', 'anon no lee a quién avisar');
  perform pg_temp.debe_fallar('select count(*) from solicitudes', 'permission denied', 'anon no lee solicitudes');
  perform pg_temp.sistema();
  select * into r from datos_aviso_liga(s_gaby);
  perform pg_temp.igual(r.dueno_correo || ' ' || r.cliente_nombre, 'gaby@tasa.test Cliente Gaby'::text, 'El servidor sabe a quién avisar');
end;
$$;

-- @@ Seguimiento igual por los cuatro orígenes
-- Comisionista desde su cuenta, liga de comisionista, liga de equipo y
-- liga de admin_org: misma cotización, misma aceptación, mismo folio de
-- Notion. Al final cada dueño lee exactamente lo mismo: folio, estatus,
-- fechas e historial.
do $$
declare
  xg      uuid := pg_temp.xg();
  notion  uuid := pg_temp.notion_xg();
  ana     uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  xchel   uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  eva     uuid;
  cod_ana text;  cod_eva text;  cod_xchel text;
  serv    uuid;
  cuenta  uuid;
  v_aviso integer;
  una     uuid;
  s       uuid[] := '{}';
  dueno   text[] := array['xchel+ana@arqosuv.com', 'xchel+ana@arqosuv.com', 'eva@tasa.test', 'xchel@arqosuv.com'];
  origen  text[] := array['comisionista directo', 'liga de comisionista', 'liga de equipo', 'liga de admin_org'];
  ref     text;
  visto   text;
  i       integer;
begin
  perform pg_temp.sistema();
  insert into personas (nombre, correo, organizacion_activa) values ('Eva Equipo', 'eva@tasa.test', xg) returning id into eva;
  insert into membresias (persona_id, organizacion_id, rol) values (eva, xg, 'equipo');
  insert into auth.users (email) values ('eva@tasa.test');
  select codigo_referido into cod_ana from comisionistas where persona_id = ana and organizacion_id = xg;
  select codigo_referido into cod_eva from membresias where persona_id = eva and organizacion_id = xg;
  select codigo_referido into cod_xchel from membresias where persona_id = xchel and organizacion_id = xg;
  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;
  select id into cuenta from cuentas_receptoras where organizacion_id = xg limit 1;
  select aviso_version into v_aviso from ajustes where organizacion_id = xg;

  -- Los cuatro caminos de entrada.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  insert into solicitudes (organizacion_id, comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
  values (xg, ana, 'cotizacion', 'portal', serv, 'Calle Seguimiento 1', 'Cliente Seg 1') returning id into una;
  s := s || una;
  perform pg_temp.como(null);
  select solicitud into una from pedir_por_liga('xg', cod_ana, 'Cliente Seg 2', '4425550002', null, serv, true,
    'Calle Seguimiento 2', 'casa', null, null, v_aviso, 'ip-seg-2', 0);
  s := s || una;
  select solicitud into una from pedir_por_liga('xg', cod_eva, 'Cliente Seg 3', '4425550003', null, serv, true,
    'Calle Seguimiento 3', 'casa', null, null, v_aviso, 'ip-seg-3', 0);
  s := s || una;
  select solicitud into una from pedir_por_liga('xg', cod_xchel, 'Cliente Seg 4', '4425550004', null, serv, false,
    'Calle Seguimiento 4', 'casa', null, null, v_aviso, 'ip-seg-4', 0);
  s := s || una;

  -- Misma cotización, aceptada por quien puede (el comisionista o el staff), mismo paso por Notion.
  perform pg_temp.sistema();
  for i in 1..4 loop
    insert into cotizaciones (solicitud_id, monto_honorarios, cuenta_receptora_id, vigente_hasta)
    values (s[i], 3000, cuenta, hoy_mx() + 15);
  end loop;
  for i in 1..4 loop
    perform pg_temp.como(case when i <= 2 then 'xchel+ana@arqosuv.com' else 'xchel@arqosuv.com' end);
    perform aceptar_cotizacion((select id from cotizaciones where solicitud_id = s[i] and estado = 'emitida'));
  end loop;
  perform pg_temp.sistema();
  for i in 1..4 loop
    perform registrar_registro_externo(notion, s[i], 'seguimiento-' || i);
    perform registrar_lectura(notion, 'seguimiento-' || i, 'MGP-2026-860' || i || ' Cliente Seg ' || i, 'En proceso', null);
  end loop;

  -- Cada dueño, con su sesión, ve lo mismo que el comisionista directo.
  for i in 1..4 loop
    perform pg_temp.como(dueno[i]);
    select coalesce(replace(folio, 'MGP-2026-860' || i, 'FOLIO'), '(sin folio)') || ' ' || estatus_publico || ' ' || estado
           || ' ' || (aceptada_en is not null) || ' ' || (creado_en is not null)
           || ' ' || (select string_agg(h.estatus_publico, '>' order by h.desde) from historial_estatus h where h.solicitud_id = s[i])
           || ' ' || (select count(*) from cotizaciones c where c.solicitud_id = s[i] and c.estado = 'aceptada')
      into visto from solicitudes where id = s[i];
    if i = 1 then
      ref := visto;
      perform pg_temp.igual(ref like 'FOLIO en_elaboracion tramite true true %', true, 'Comisionista directo: ve folio y estatus (' || ref || ')');
    else
      perform pg_temp.igual(visto, ref, 'Por ' || origen[i] || ': el dueño ve el mismo seguimiento');
    end if;
  end loop;

  -- Solo lo suyo, y solo lectura.
  perform pg_temp.como('eva@tasa.test');
  perform pg_temp.igual((select count(*) from solicitudes), 1::bigint, 'El equipo ve solo lo atribuido a su liga');
  perform pg_temp.igual((select count(*) from comisiones), 0::bigint, 'Y ninguna comisión');
  update solicitudes set cliente_nombre = 'Otro' where id = s[3];
  perform pg_temp.sistema();
  perform pg_temp.igual((select cliente_nombre from solicitudes where id = s[3]), 'Cliente Seg 3'::text, 'Y no la puede modificar');
  update solicitudes set liga_sin_dueno = true where id = s[3];
  perform pg_temp.como('eva@tasa.test');
  perform pg_temp.igual((select count(*) from solicitudes), 0::bigint, 'Si llegó estando inactivo, es de la organización y no la ve');
end;
$$;

-- @@ Fecha de entrega
do $$
declare
  notion uuid := pg_temp.notion_xg();
  base   solicitudes%rowtype;
  t      uuid;
  u      uuid;
begin
  perform pg_temp.sistema();
  select * into base from solicitudes where organizacion_id = pg_temp.xg() and comisionista_id is not null and marca_id is not null limit 1;
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, folio, externo_id, aceptada_en, creado_por)
  values (base.comisionista_id, 'tramite_directo', 'admin', base.servicio_id, 'Calle Entrega 1', 'Cliente Entrega', base.marca_id,
          base.cuenta_receptora_id, 1000, 'tramite', 'en_elaboracion', 'MGP-2026-7101', 'prueba-entrega', now(), base.creado_por)
  returning id into t;
  perform pg_temp.igual((select fecha_entrega from solicitudes where id = t), null::date, 'En elaboración: sin fecha de entrega');

  -- Desde Notion.
  perform registrar_lectura(notion, 'prueba-entrega', 'MGP-2026-7101 Cliente Entrega', 'Entregado', null);
  perform pg_temp.igual((select fecha_entrega from solicitudes where id = t), hoy_mx(), 'Pasa a Entregado desde Notion: fecha de hoy');
  update solicitudes set fecha_entrega = hoy_mx() - 40 where id = t;
  perform registrar_lectura(notion, 'prueba-entrega', 'MGP-2026-7101 Cliente Entrega', 'Cerrado', null);
  perform pg_temp.igual((select fecha_entrega from solicitudes where id = t), hoy_mx() - 40, 'Otra lectura en Entregado no la mueve');
  perform registrar_lectura(notion, 'prueba-entrega', 'MGP-2026-7101 Cliente Entrega', 'En revisión', null);
  perform pg_temp.igual((select fecha_entrega from solicitudes where id = t), null::date, 'Si se revierte, se limpia');

  -- Desde Tasa, y al pagarse se conserva.
  update solicitudes set estatus_publico = 'entregado' where id = t;
  perform pg_temp.igual((select fecha_entrega from solicitudes where id = t), hoy_mx(), 'Pasa a Entregado desde Tasa: fecha de hoy');
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (t, 'comprobante', 1000, hoy_mx(), pg_temp.xg() || '/x/entrega.pdf', base.comisionista_id);
  update pagos set estado = 'confirmado' where solicitud_id = t;
  perform liquidar_si_completo(t);
  perform pg_temp.igual((select estatus_publico || ' ' || fecha_entrega from solicitudes where id = t), 'pagado ' || hoy_mx(),
    'Entregado → Pagado conserva la fecha de entrega');

  -- Pagado sin haberse entregado: no inventa fecha.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id,
                           cuenta_receptora_id, monto_honorarios, estado, estatus_publico, aceptada_en, creado_por)
  values (base.comisionista_id, 'tramite_directo', 'admin', base.servicio_id, 'Calle Entrega 2', 'Cliente Pago Antes', base.marca_id,
          base.cuenta_receptora_id, 1000, 'tramite', 'en_elaboracion', now(), base.creado_por)
  returning id into u;
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (u, 'comprobante', 1000, hoy_mx(), pg_temp.xg() || '/x/entrega2.pdf', base.comisionista_id);
  update pagos set estado = 'confirmado' where solicitud_id = u;
  perform liquidar_si_completo(u);
  perform pg_temp.igual((select estatus_publico || ' ' || coalesce(fecha_entrega::text, 'sin fecha') from solicitudes where id = u),
    'pagado sin fecha'::text, 'Pagado antes de entregar: sin fecha de entrega');
end;
$$;

-- @@ Tipos de honorario y convenios
-- Cada tipo de honorario de punta a punta (cotizar, aceptar, pagar) con
-- su comisión y su efecto en el nivel; convenio sin comisión y con % fijo.
create function pg_temp.cotizar_y_aceptar(p_sol uuid, p_cuenta uuid, p_tipo text, p_monto numeric,
                                          p_min numeric default null, p_ligada uuid default null,
                                          p_convenio uuid default null, p_motivo text default null)
returns void language plpgsql as $$
begin
  perform pg_temp.sistema();
  insert into cotizaciones (solicitud_id, monto_honorarios, cuenta_receptora_id, vigente_hasta, honorario_tipo,
                            honorario_minimo, ligada_a, convenio_id, ajuste_motivo)
  values (p_sol, p_monto, p_cuenta, hoy_mx() + 15, p_tipo, p_min, p_ligada, p_convenio, p_motivo);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform aceptar_cotizacion((select id from cotizaciones where solicitud_id = p_sol and estado = 'emitida'));
  perform pg_temp.sistema();
end;
$$;

create function pg_temp.pagar(p_sol uuid) returns void language plpgsql as $$
begin
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  select p_sol, 'comprobante', monto_total, hoy_mx(), pg_temp.xg() || '/x/' || p_sol || '.pdf', comisionista_id
    from solicitudes where id = p_sol;
  update pagos set estado = 'confirmado' where solicitud_id = p_sol and estado = 'reportado';
end;
$$;

do $$
declare
  xg      uuid := pg_temp.xg();
  ana     uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  serv    uuid;
  cuenta  uuid;
  s       uuid[] := '{}';
  una     uuid;
  conv_no uuid;
  conv_10 uuid;
  i       integer;
  prom    numeric;
  prom2   numeric;
  pct     numeric;
begin
  perform pg_temp.sistema();
  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;
  select id into cuenta from cuentas_receptoras where organizacion_id = xg limit 1;
  for i in 1..6 loop
    insert into solicitudes (organizacion_id, comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
    values (xg, ana, 'cotizacion', 'portal', serv, 'Calle Honorario ' || i, 'Cliente Honorario ' || i) returning id into una;
    s := s || una;
  end loop;
  pct := porcentaje_vigente(xg, ana, mes_abierto_desde(xg, hoy_mx()));

  -- Convenios: los crea admin_org; finanzas los lee; el comisionista no los ve.
  perform pg_temp.como('xchel@arqosuv.com');
  insert into convenios (nombre, contacto, comision_regla) values ('Convenio Sin Comisión', 'Lic. Prueba', 'ninguna') returning id into conv_no;
  insert into convenios (nombre, comision_regla, comision_pct) values ('Convenio 10%', 'fija', 10) returning id into conv_10;
  insert into convenio_precios (convenio_id, servicio_id, monto) values (conv_no, serv, 2500);
  insert into convenio_precios (convenio_id, servicio_id, sin_costo, monto) values (conv_10, serv, true, 0);
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) from convenios where id in (conv_no, conv_10)), 2::bigint, 'Finanzas lee los convenios para cotizar');
  perform pg_temp.debe_fallar($q$insert into convenios (nombre) values ('De finanzas')$q$, 'row-level security', 'Solo admin_org los crea');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from convenios), 0::bigint, 'El comisionista no ve los convenios');
  perform pg_temp.igual((select count(*) from convenio_precios), 0::bigint, 'Ni su tabulador');
  perform pg_temp.sistema();

  -- 1. Fijo: como siempre, comisión con el % del nivel, y suma para el nivel.
  select promedio into prom from calcular_nivel(xg, ana, (mes_abierto_desde(xg, hoy_mx()) + interval '1 month')::date);
  perform pg_temp.cotizar_y_aceptar(s[1], cuenta, 'fijo', 4000);
  perform pg_temp.pagar(s[1]);
  perform pg_temp.igual((select porcentaje || ' ' || base from comisiones where solicitud_id = s[1]), pct || ' 4000.00',
    'Fijo: comisión con el % del nivel sobre el honorario');
  select promedio into prom2 from calcular_nivel(xg, ana, (mes_abierto_desde(xg, hoy_mx()) + interval '1 month')::date);
  perform pg_temp.igual(prom2 > prom, true, 'Fijo: cuenta para el nivel');

  -- 2. Sin costo, ligado al fijo: $0, nunca comisión.
  perform pg_temp.debe_fallar(format($q$insert into cotizaciones (solicitud_id, monto_honorarios, cuenta_receptora_id, vigente_hasta, honorario_tipo)
    values (%L, 100, %L, hoy_mx() + 1, 'sin_costo')$q$, s[2], cuenta), 'cotizaciones_honorario_coherente', 'Sin costo es $0');
  perform pg_temp.debe_fallar(format($q$insert into cotizaciones (solicitud_id, monto_honorarios, cuenta_receptora_id, vigente_hasta, ligada_a)
    values (%L, 100, %L, hoy_mx() + 1, %L)$q$, s[2], cuenta, s[1]), 'cotizaciones_honorario_coherente', 'Solo sin costo se liga');
  perform pg_temp.cotizar_y_aceptar(s[2], cuenta, 'sin_costo', 0, null, s[1]);
  perform pg_temp.igual((select honorario_tipo || ' ' || monto_honorarios || ' ' || (ligada_a = s[1]) || ' ' || estado from solicitudes where id = s[2]),
    'sin_costo 0.00 true tramite'::text, 'Sin costo: se acepta y queda ligado al trabajo que cobra');
  perform liquidar_si_completo(s[2]);
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s[2]), 0::bigint, 'Sin costo: nunca genera comisión');

  -- 3. Estimado con rango: el máximo manda hasta fijar el final.
  perform pg_temp.cotizar_y_aceptar(s[3], cuenta, 'estimado', 5000, 2000);
  perform pg_temp.igual((select monto_honorarios || ' ' || honorario_minimo || ' ' || honorario_estimado || ' ' || (honorario_final_en is null) from solicitudes where id = s[3]),
    '5000.00 2000.00 5000.00 true'::text, 'Estimado: se acepta con el máximo del rango y sin final');
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (s[3], 'comprobante', 5000, hoy_mx(), xg || '/x/estimado.pdf', ana);
  perform pg_temp.debe_fallar(format($q$update pagos set estado = 'confirmado' where solicitud_id = %L$q$, s[3]),
    'honorario final', 'Sin honorario final no se confirma el pago que lo liquidaría');
  update solicitudes set estatus_publico = 'entregado' where id = s[3];
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s[3] and tipo = 'estimado_sin_final' and resuelta_en is null),
    1::bigint, 'Entregado desde Notion sin final: alerta');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select fijar_honorario_final(%L, 4000, 'Visita extra')$q$, s[3]), 'Solo administración o finanzas',
    'El comisionista no fija el honorario final');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format($q$select fijar_honorario_final(%L, 4000, '')$q$, s[3]), 'motivo', 'El final lleva motivo');
  perform fijar_honorario_final(s[3], 4000, 'Superficie menor a la estimada');
  perform pg_temp.sistema();
  perform pg_temp.igual((select monto_honorarios || ' ' || honorario_estimado || ' ' || (honorario_final_en is not null) from solicitudes where id = s[3]),
    '4000.00 5000.00 true'::text, 'Finanzas fija el final; el estimado se conserva');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'solicitudes' and registro_id = s[3]::text
                            and motivo = 'Honorario final: Superficie menor a la estimada'
                            and antes->>'monto_honorarios' = '5000.00' and despues->>'monto_honorarios' = '4000.00'),
    1::bigint, 'Bitácora con antes, después y motivo');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s[3] and tipo = 'estimado_sin_final' and resuelta_en is null),
    0::bigint, 'Al fijarlo, la alerta se resuelve');
  -- Se reportó el estimado y el final quedó abajo: se rechaza con motivo y se reporta el monto correcto.
  update pagos set estado = 'rechazado', motivo_rechazo = 'El honorario final es menor' where solicitud_id = s[3] and estado = 'reportado';
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  values (s[3], 'comprobante', 4000, hoy_mx(), xg || '/x/estimado-final.pdf', ana);
  update pagos set estado = 'confirmado' where solicitud_id = s[3] and estado = 'reportado';
  perform pg_temp.igual((select porcentaje || ' ' || base from comisiones where solicitud_id = s[3]), pct || ' 4000.00',
    'Estimado: la comisión va sobre el honorario final pagado');

  -- 4. Convenio sin comisión: ni comisión ni nivel; con motivo de ajuste en bitácora.
  perform pg_temp.cotizar_y_aceptar(s[4], cuenta, 'fijo', 2300, null, null, conv_no, 'Descuento por volumen');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'cotizaciones' and accion = 'INSERT' and motivo = 'Ajuste al convenio: Descuento por volumen'),
    1::bigint, 'Ajuste al precio del convenio: motivo en bitácora');
  perform pg_temp.igual((select comision_regla from solicitudes where id = s[4]), 'ninguna'::text, 'El trabajo hereda la regla del convenio');
  select promedio into prom from calcular_nivel(xg, ana, (mes_abierto_desde(xg, hoy_mx()) + interval '1 month')::date);
  perform pg_temp.pagar(s[4]);
  perform pg_temp.igual((select (pagado_en is not null) || ' ' || (select count(*) from comisiones where solicitud_id = s[4]) from solicitudes where id = s[4]),
    'true 0'::text, 'Convenio sin comisión: se paga sin comisión');
  select promedio into prom2 from calcular_nivel(xg, ana, (mes_abierto_desde(xg, hoy_mx()) + interval '1 month')::date);
  perform pg_temp.igual(prom2, prom, 'Convenio sin comisión: no cuenta para el nivel');

  -- 5. Convenio con 10% fijo: sustituye el % del nivel y el cierre no lo recalcula.
  perform pg_temp.cotizar_y_aceptar(s[5], cuenta, 'fijo', 3000, null, null, conv_10);
  update convenios set comision_pct = 25 where id = conv_10;
  perform pg_temp.pagar(s[5]);
  perform pg_temp.igual((select porcentaje || ' ' || monto || ' ' || provisional from comisiones where solicitud_id = s[5]),
    '10.00 300.00 false'::text, 'Convenio 10%: comisión al % del convenio vigente al cotizar');
  perform recalcular_comisiones_del_mes(xg, mes_abierto_desde(xg, hoy_mx()));
  perform pg_temp.igual((select porcentaje from comisiones where solicitud_id = s[5]), 10.00::numeric, 'El cierre no le pone el % del nivel');

  -- 6. Convenio "sin costo" por servicio y trabajo directo estimado.
  update solicitudes set marca_id = (select id from marcas where organizacion_id = xg limit 1), cuenta_receptora_id = cuenta,
         monto_honorarios = 7000, honorario_tipo = 'estimado', estado = 'tramite', estatus_publico = 'aceptada', aceptada_en = now()
   where id = s[6];
  perform pg_temp.igual((select honorario_estimado from solicitudes where id = s[6]), 7000.00::numeric,
    'Cotizar y aceptar (trámite directo) estimado: guarda su estimado');
  update solicitudes set externo_id = 'pagina-estimado' where id = s[6];
  perform pg_temp.como('xchel@arqosuv.com');
  perform fijar_honorario_final(s[6], 6500, 'Ajuste final');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from por_actualizar_monto_afuera(pg_temp.notion_xg()) where solicitud_id = s[6] and monto = 6500),
    1::bigint, 'Notion: "Cotización" se actualiza al fijar el final');
  perform registrar_monto_afuera(pg_temp.notion_xg(), s[6]);
  perform pg_temp.igual((select count(*) from por_actualizar_monto_afuera(pg_temp.notion_xg()) where solicitud_id = s[6]), 0::bigint,
    'Y una vez escrito, ya no se vuelve a mandar');
end;
$$;

-- @@ Guardar convenio en una pantalla
-- Lo que hace "Guardar" en Catálogos → Convenios: datos y precios juntos.
do $$
declare
  xg    uuid := pg_temp.xg();
  s1    uuid;  s2  uuid;  s3 uuid;
  marca uuid;
  conv  uuid;
begin
  perform pg_temp.sistema();
  select id into s1 from servicios where organizacion_id = xg and activo order by nombre limit 1;
  select id into s2 from servicios where organizacion_id = xg and activo order by nombre offset 1 limit 1;
  select id into s3 from servicios where organizacion_id = xg and activo order by nombre offset 2 limit 1;
  select id into marca from marcas where organizacion_id = xg limit 1;

  perform pg_temp.como('xchel@arqosuv.com');
  conv := guardar_convenio(null,
    jsonb_build_object('nombre', 'Notaría 4', 'contacto', 'Lic. Ruiz', 'vigente_desde', '2026-11-01', 'vigente_hasta', '2027-10-31',
                       'notas', 'Convenio anual', 'comision_regla', 'ninguna'),
    jsonb_build_array(
      jsonb_build_object('servicio_id', s1, 'honorario_tipo', 'sin_costo', 'nota', 'Sin costo si contrata el avalúo'),
      jsonb_build_object('servicio_id', s2, 'marca_id', marca, 'honorario_tipo', 'fijo', 'monto', '3500'),
      jsonb_build_object('servicio_id', s3, 'honorario_tipo', 'estimado', 'monto', '9000', 'monto_minimo', '6000')));
  perform pg_temp.igual(
    (select string_agg(cp.honorario_tipo || ':' || cp.monto || ':' || coalesce(cp.monto_minimo::text, '-') || ':' || cp.sin_costo, ' ' order by cp.honorario_tipo)
       from convenio_precios cp where cp.convenio_id = conv),
    'estimado:9000.00:6000.00:false fijo:3500.00:-:false sin_costo:0.00:-:true'::text,
    'Se guardan datos y precios juntos: fijo, sin costo y estimado con rango');
  perform pg_temp.igual((select nota from convenio_precios where convenio_id = conv and servicio_id = s1), 'Sin costo si contrata el avalúo'::text,
    'Con su nota');

  -- Editar: se quita un servicio y se cambia otro.
  perform guardar_convenio(conv,
    jsonb_build_object('nombre', 'Notaría 4', 'comision_regla', 'fija', 'comision_pct', '12.5', 'activo', true),
    jsonb_build_array(jsonb_build_object('servicio_id', s2, 'honorario_tipo', 'fijo', 'monto', '3800')));
  perform pg_temp.igual((select count(*) || ' ' || max(monto) from convenio_precios where convenio_id = conv), '1 3800.00'::text,
    'Al editar, lo que ya no viene se quita y lo demás se reemplaza');
  perform pg_temp.igual((select comision_regla || ' ' || comision_pct from convenios where id = conv), 'fija 12.50'::text, 'Y la comisión cambia');

  -- Si algo no cuadra, no se guarda nada y el mensaje dice qué.
  perform pg_temp.debe_fallar(format($q$select guardar_convenio(%L, '{"nombre":"Notaría 4","comision_regla":"normal"}',
    jsonb_build_array(jsonb_build_object('servicio_id', %L, 'honorario_tipo', 'fijo', 'monto', '')))$q$, conv, s1),
    'escribe el precio', 'Precio vacío: mensaje claro con el servicio');
  perform pg_temp.igual((select comision_regla from convenios where id = conv), 'fija'::text, 'Y no se guardó nada a medias');
  perform pg_temp.debe_fallar($q$select guardar_convenio(null, '{"nombre":"X","comision_regla":"normal"}', '[]')$q$,
    'nombre del cliente', 'Nombre obligatorio');
  perform pg_temp.debe_fallar($q$select guardar_convenio(null, '{"nombre":"Otro","comision_regla":"fija"}', '[]')$q$,
    'fijo de comisión', 'El % fijo es obligatorio');
  perform pg_temp.debe_fallar($q$select guardar_convenio(null, '{"nombre":"Otro","vigente_desde":"2027-01-01","vigente_hasta":"2026-01-01"}', '[]')$q$,
    'vigencia', 'Vigencia al revés');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar($q$select guardar_convenio(null, '{"nombre":"De finanzas"}', '[]')$q$,
    'Solo administración', 'Finanzas no edita convenios');

  -- El código anterior solo escribía sin_costo: se sigue entendiendo.
  perform pg_temp.como('xchel@arqosuv.com');
  insert into convenio_precios (convenio_id, servicio_id, sin_costo, monto) values (conv, s3, true, 0);
  perform pg_temp.igual((select honorario_tipo from convenio_precios where convenio_id = conv and servicio_id = s3), 'sin_costo'::text,
    'Un precio guardado como sin_costo queda de tipo sin costo');
end;
$$;

-- @@ Organización DEMO: nada sale de Tasa
do $$
declare
  v_demo uuid := (select id from organizaciones where slug = 'demo');
  s      uuid;
begin
  perform pg_temp.sistema();
  update organizaciones set demo = true where id = v_demo;
  perform pg_temp.igual(organizacion_es_demo('demo'), true, 'La app sabe que DEMO es demo (y no le manda correos)');
  perform pg_temp.igual(organizacion_es_demo('xg'), false, 'XG no es demo');

  -- Notion: no se activa ni se sincroniza.
  perform pg_temp.como('xchel+demo-admin@arqosuv.com');
  perform pg_temp.debe_fallar($q$select activar_conector('notion')$q$, 'demostración', 'DEMO no se conecta a Notion');
  perform pg_temp.sistema();
  insert into conectores (organizacion_id, tipo, activo, credencial_id) values (v_demo, 'notion', true, gen_random_uuid())
  on conflict do nothing;
  perform pg_temp.igual((select count(*) from conectores_para_sincronizar() where organizacion_id = v_demo), 0::bigint,
    'Aunque tuviera un conector activo, el cron no lo sincroniza');
  delete from conectores where organizacion_id = v_demo and tipo = 'notion';

  -- Cron: no le vence cotizaciones.
  perform set_config('tasa.org', v_demo::text, true);
  insert into solicitudes (organizacion_id, comisionista_id, tipo, servicio_id, inmueble_direccion, cliente_nombre)
  select v_demo, c.persona_id, 'cotizacion', (select id from servicios where organizacion_id = v_demo limit 1), 'Calle Vencida', 'Cliente Demo Vencido'
    from comisionistas c where c.organizacion_id = v_demo limit 1
  returning id into s;
  insert into cotizaciones (solicitud_id, monto_honorarios, cuenta_receptora_id, vigente_hasta)
  values (s, 1000, (select id from cuentas_receptoras where organizacion_id = v_demo limit 1), hoy_mx() + 1);
  update cotizaciones set vigente_hasta = hoy_mx() - 1 where solicitud_id = s;
  perform vencer_cotizaciones();
  perform pg_temp.igual((select estado from solicitudes where id = s), 'cotizada'::text, 'El cron no vence cotizaciones de DEMO');
end;
$$;

-- @@ Bono de referidos
-- Cada regla del bono, con el mes en curso (abierto) como mes del cálculo.
-- Los trabajos pagados se insertan con su mes de cierre para poder armar
-- historia (activos, vigencia, pérdida) sin esperar meses.
create function pg_temp.comisionista(p_nombre text, p_referidor uuid default null, p_alta date default null, p_tel text default null)
returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into personas (nombre, correo, telefono, organizacion_activa)
  values (p_nombre, lower(replace(p_nombre, ' ', '.')) || '@ref.test', p_tel, pg_temp.xg()) returning id into v;
  insert into membresias (persona_id, organizacion_id, rol) values (v, pg_temp.xg(), 'comisionista');
  insert into comisionistas (persona_id, slug, fecha_alta, referido_por, curp)
  values (v, lower(replace(p_nombre, ' ', '-')), coalesce(p_alta, (mes_de(hoy_mx()) - interval '12 months')::date), p_referidor,
          'REFX900101H' || translate(substr(md5(p_nombre), 1, 5), '0123456789abcdef', 'ABCDEFGHIJKLMNOP') || '00');
  return v;
end;
$$;

-- Un trabajo pagado de `p_com` en el mes `p_mes` (honorarios, y opcionalmente su comisión ya devengada en %).
create function pg_temp.pagado(p_com uuid, p_honorarios numeric, p_mes date, p_pct_comision numeric default null,
                               p_regla text default 'normal', p_terceros numeric default 0)
returns uuid language plpgsql as $$
declare s uuid; base solicitudes%rowtype;
begin
  select * into base from solicitudes where organizacion_id = pg_temp.xg() and marca_id is not null and cuenta_receptora_id is not null limit 1;
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, monto_terceros, estado, estatus_publico, aceptada_en,
                           pagado_en, mes_cierre, comision_regla, comision_pct)
  values (p_com, 'tramite_directo', 'admin', base.servicio_id, 'Calle Referidos', 'Cliente Referidos', base.marca_id, base.cuenta_receptora_id,
          true, p_honorarios, p_terceros, 'tramite', 'pagado', p_mes, p_mes + 5, mes_de(p_mes), p_regla,
          case when p_regla = 'fija' then 10 end)
  returning id into s;
  -- Sin convenio la base pone "normal"; aquí se simula la regla que traería un convenio.
  update solicitudes set comision_regla = p_regla, comision_pct = case when p_regla = 'fija' then 10 end where id = s;
  if p_pct_comision is not null then
    insert into comisiones (comisionista_id, solicitud_id, tipo, base, porcentaje, monto, mes, nota)
    values (p_com, s, 'comision', p_honorarios, p_pct_comision, round(p_honorarios * p_pct_comision / 100, 2), mes_de(p_mes), 'Prueba');
  end if;
  return s;
end;
$$;

do $$
declare
  xg   uuid := pg_temp.xg();
  m    date := mes_de(hoy_mx());
  r    uuid;  r2 uuid;  r3 uuid;  q uuid[] := '{}';  z uuid;  vieja uuid;  s uuid;  t uuid;  eva uuid;
  i    integer;
  v    uuid;
begin
  perform pg_temp.sistema();
  perform set_config('tasa.org', xg::text, true);

  -- Escala.
  perform pg_temp.igual((select string_agg(escalon_referidos(xg, n)::text, ' ' order by n) from unnest(array[0,1,2,3,4,5,7,8,20]) n),
    '0 2.00 2.00 3.00 3.00 4.00 4.00 5.00 5.00'::text, 'Escala: 1–2 → 2%, 3–4 → 3%, 5–7 → 4%, 8+ → 5%');

  -- Rita refiere a 3; los 3 activos y ella también (trabajo pagado este mes) → 3%.
  r := pg_temp.comisionista('Rita Ref', null, null, '4425550001');
  perform pg_temp.pagado(r, 5000, m);
  for i in 1..3 loop
    q := q || pg_temp.comisionista('Ref Q' || i, r);
  end loop;
  perform pg_temp.igual((select count(*) from vinculos_referido where referidor_id = r and estado = 'activo'), 3::bigint,
    'Cada referido tiene su vínculo (sigue a referido_por)');
  perform pg_temp.igual((select count(*) from vinculos_referido where referidor_id = r and inicio is null), 3::bigint,
    'Vínculo en espera hasta el primer trabajo pagado del referido');
  s := pg_temp.pagado(q[1], 10000, m, null, 'normal', 2000);
  perform pg_temp.pagado(q[2], 8000, m);
  perform pg_temp.pagado(q[3], 6000, m);
  perform pg_temp.igual((select porcentaje || ' ' || monto from bonos_referido_calculados(xg, m) where solicitud = s),
    '3.00 300.00'::text, 'Base: honorarios sin IVA ni terceros (10,000 × 3%), con 3 activos');

  -- Un referido sin trabajo pagado en los últimos 3 meses no cuenta como activo.
  vieja := pg_temp.comisionista('Ref Viejo', r);
  perform pg_temp.pagado(vieja, 4000, (m - interval '3 months')::date);
  perform pg_temp.igual((select max(activos) from bonos_referido_calculados(xg, m) where beneficiario = r), 3,
    'Activo = trabajo pagado en los últimos 3 meses (el de hace 4 no cuenta)');
  -- Dos activos más → 5 → 4%.
  for i in 4..5 loop
    q := q || pg_temp.comisionista('Ref Q' || i, r);
    perform pg_temp.pagado(q[i], 3000, (m - interval '1 month')::date);
  end loop;
  perform pg_temp.igual((select porcentaje from bonos_referido_calculados(xg, m) where solicitud = s), 4.00::numeric,
    'Con 5 referidos activos sube a 4%');

  -- Sin costo y convenio "sin comisión" no generan bono.
  t := pg_temp.pagado(q[2], 2000, m, null, 'ninguna');
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 0::bigint,
    'Convenio sin comisión: no genera bono');

  -- Tope 30%: el referido con 28% → el bono (4%) se recorta a 2% y queda anotado.
  t := pg_temp.pagado(q[3], 10000, m, 28);
  perform pg_temp.igual((select monto || ' ' || tope_ajustado || ' ' || bruto from bonos_referido_calculados(xg, m) where solicitud = t),
    '200.00 true 400.00'::text, 'Tope 30% por trabajo: se recorta el bono, no la comisión del referido');

  -- Al guardar (cierre): comisiones tipo referido con nota; la comisión del referido no cambia.
  perform calcular_bonos_referido(xg, m);
  perform pg_temp.igual((select count(*) from comisiones where comisionista_id = r and mes = m and tipo = 'referido'), 4::bigint,
    'El cierre guarda una línea "Bono de referidos" por trabajo');
  perform pg_temp.igual((select nota like 'Bono ajustado por tope%' from comisiones where solicitud_id = t and tipo = 'referido'), true,
    'La línea recortada dice "Bono ajustado por tope"');
  perform pg_temp.igual((select monto from comisiones where solicitud_id = t and tipo = 'comision'), 2800.00::numeric,
    'Sale de la reserva: la comisión del referido queda igual');
  perform calcular_bonos_referido(xg, m);
  perform pg_temp.igual((select count(*) from comisiones where comisionista_id = r and mes = m and tipo = 'referido'), 4::bigint,
    'Recalcular no duplica');

  -- Un solo nivel: Z, referido de Q1, genera bono a Q1 (si está activo), nunca a Rita.
  z := pg_temp.comisionista('Ref Z', q[1]);
  t := pg_temp.pagado(z, 5000, m);
  perform pg_temp.igual((select string_agg(beneficiario::text, ',') from bonos_referido_calculados(xg, m) where solicitud = t), q[1]::text,
    'Un solo nivel: el referido del referido no le genera bono al primero');

  -- Vigencia: 12 meses desde el primer trabajo pagado (no desde el registro).
  v := (select id from vinculos_referido where referido_id = vieja);
  t := pg_temp.pagado(vieja, 1000, (m - interval '14 months')::date);
  t := pg_temp.pagado(vieja, 7000, m);
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 0::bigint,
    'Vencido: primer pago hace 14 meses, ya no genera bono');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format($q$select cambiar_vinculo(%L, 'ampliar', hoy_mx() + 60, 'Convenio especial')$q$, v), 'Solo admin_org',
    'Solo admin_org cambia la vigencia');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select cambiar_vinculo(%L, 'ampliar', hoy_mx() + 60, '')$q$, v), 'motivo', 'Con motivo');
  perform cambiar_vinculo(v, 'ampliar', hoy_mx() + 60, 'Convenio especial');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 1::bigint, 'Ampliar: vuelve a generar');
  perform pg_temp.como('xchel@arqosuv.com');
  perform cambiar_vinculo(v, 'quitar', null, 'Ya no aplica');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 0::bigint, 'Quitar: ya no genera');
  perform pg_temp.igual((select string_agg(tipo, ',' order by creado_en) from eventos_vinculo where vinculo_id = v), 'ampliar,quitar'::text,
    'Cada cambio queda en su historial (y en bitácora)');

  -- Actividad del que refiere: sin trabajo pagado en 3 meses, ese mes no cobra.
  r2 := pg_temp.comisionista('Raul Inactivo');
  perform pg_temp.pagado(r2, 3000, (m - interval '4 months')::date);
  q := q || pg_temp.comisionista('Ref de Raul', r2);
  t := pg_temp.pagado(q[6], 9000, m);
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 0::bigint,
    'El que refiere sin trabajos pagados en 3 meses no cobra ese mes (no se acumula)');

  -- Pérdida: 6 meses sin trabajos pagados → vínculos liberados.
  r3 := pg_temp.comisionista('Rosa Perdida', null, (m - interval '10 months')::date);
  perform pg_temp.pagado(r3, 3000, (m - interval '7 months')::date);
  q := q || pg_temp.comisionista('Ref de Rosa', r3);
  perform actualizar_vinculos(xg, m);
  perform pg_temp.igual((select estado from vinculos_referido where referido_id = q[7]), 'liberado'::text,
    '6 meses sin trabajos pagados: sus referidos quedan liberados');
  perform pg_temp.igual((select count(*) from eventos_vinculo e join vinculos_referido vr on vr.id = e.vinculo_id
                          where vr.referido_id = q[7] and e.tipo = 'liberar'), 1::bigint, 'Con su evento');
  perform pg_temp.igual((select inicio is not null from vinculos_referido where referido_id = q[1]), true,
    'Al aprobar, el vínculo arranca con el primer trabajo pagado del referido');

  -- Equipo: % fijo con los dos interruptores; admin_org nunca.
  insert into personas (nombre, correo, organizacion_activa) values ('Eva Bono', 'eva.bono@ref.test', xg) returning id into eva;
  insert into membresias (persona_id, organizacion_id, rol, bono_referido, bono_referido_pct) values (eva, xg, 'equipo', true, 2.5);
  q := q || pg_temp.comisionista('Ref de Eva');
  update comisionistas set referido_por_miembro = eva where persona_id = q[8];
  t := pg_temp.pagado(q[8], 8000, m);
  update ajustes set bono_referido_equipo = false where organizacion_id = xg;
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 0::bigint,
    'Equipo: con el interruptor de la organización apagado no cobra');
  update ajustes set bono_referido_equipo = true where organizacion_id = xg;
  perform pg_temp.igual((select tipo || ' ' || porcentaje || ' ' || monto from bonos_referido_calculados(xg, m) where solicitud = t),
    'equipo 2.50 200.00'::text, 'Equipo: su % fijo, sin escala');
  perform calcular_bonos_referido(xg, m);
  perform pg_temp.igual((select count(*) from bonos_equipo where persona_id = eva and mes = m), 1::bigint, 'Va en bonos_equipo (registro aparte)');
  update membresias set bono_referido = true, bono_referido_pct = 5 where persona_id = (select id from personas where correo = 'xchel@arqosuv.com') and organizacion_id = xg;
  update comisionistas set referido_por_miembro = (select id from personas where correo = 'xchel@arqosuv.com') where persona_id = q[8];
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = t), 0::bigint, 'admin_org nunca cobra');

  -- Antifraude: el mismo teléfono anula el código al pedir el alta; la misma CLABE anula el vínculo.
  perform pg_temp.igual(es_autorreferido(xg, r, 'otro@correo.test', null, null, '+52 442 555 0001'), true,
    'Mismo teléfono que quien invita: autorreferido');
  update comisionistas set clabe_cobro = '002180000000000012' where persona_id = r;
  update comisionistas set clabe_cobro = '002180000000000012' where persona_id = q[2];
  perform pg_temp.igual((select estado from vinculos_referido where referido_id = q[2]), 'anulado'::text,
    'Misma CLABE de cobro que quien lo invitó: vínculo anulado');
  perform pg_temp.debe_fallar($q$update comisionistas set clabe_cobro = '002180000000000013' where persona_id = (select id from personas where correo = 'rita.ref@ref.test')$q$,
    'comisionistas_clabe_cobro_check', 'La CLABE de cobro se valida con su dígito de control');

  -- Lo que ve el que refiere.
  insert into auth.users (email) values ('rita.ref@ref.test');
  perform pg_temp.como('rita.ref@ref.test');
  perform pg_temp.igual((select count(*) > 0 from mis_referidos()), true, 'El que refiere ve "Mis referidos"');
  -- Le quedan 4 activos (uno anulado por CLABE y otro quitado): 3%, y el siguiente escalón es desde 5.
  perform pg_temp.igual((select activos || ' ' || porcentaje || ' ' || siguiente_desde from mi_resumen_referidos()), '4 3.00 5'::text,
    'Ve su escalón actual y desde cuántos activos sube');
end;
$$;

-- @@ Tarjeta digital
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid;
  serv uuid;
  d    jsonb;
  t    uuid;
  cod  text;
begin
  perform pg_temp.sistema();
  ana := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  select codigo_referido into cod from comisionistas where persona_id = ana and organizacion_id = xg;
  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;
  perform pg_temp.igual(palabra_prohibida('Soy Perito Valuador'), 'perito'::text, 'Prohibido: perito');
  perform pg_temp.igual(palabra_prohibida('Valuadora certificada'), 'valuadora'::text, 'Prohibido: valuadora');
  perform pg_temp.igual(palabra_prohibida('Trabajo con AP 73 y mgp'), 'ap 73'::text, 'Prohibido: las marcas');
  perform pg_temp.igual(palabra_prohibida('Asesor inmobiliario en Querétaro'), null::text, 'Un texto normal pasa');

  -- Ana arma y publica su tarjeta.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select guardar_mi_tarjeta('El mejor perito de Querétaro', '4421112233', null, false, 'Querétaro', null, '{}')$q$,
    'no puede decir', 'La frase no puede decir perito');
  perform guardar_mi_tarjeta('Te ayudo con tu avalúo', null, 'ana@correo.test', false, 'Querétaro y El Marqués', '#2f6f4e', array[serv]);
  perform pg_temp.debe_fallar('select publicar_mi_tarjeta(true)', 'teléfono', 'Para publicarla pide el WhatsApp');
  perform guardar_mi_tarjeta('Te ayudo con tu avalúo', '+52 442 111 2233', 'ana@correo.test', false, 'Querétaro y El Marqués', '#2f6f4e', array[serv]);
  perform publicar_mi_tarjeta(true);

  -- La página pública: solo lo publicado, por nivel.
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = null, elite_vence = null where persona_id = ana;
  perform pg_temp.como(null);
  d := datos_tarjeta('xg', 'ana-prueba');
  perform pg_temp.igual((d->>'disponible')::boolean, true, 'Publicada: se ve sin sesión');
  perform pg_temp.igual(d->>'telefono' || ' ' || coalesce(d->>'correo', 'sin correo'), '4421112233 sin correo'::text,
    'Solo lo que decidió publicar (el correo, no)');
  perform pg_temp.igual(datos_tarjeta('xg', cod)->>'nombre', d->>'nombre',
    'También abre con su código');
  perform pg_temp.igual((d->>'nivel')::integer < 4 and jsonb_array_length(d->'servicios') = 0, true, 'Abajo de Socio Plus: sin servicios destacados');

  -- Socio Plus (o Élite): servicios y testimonios aprobados.
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = 28 where persona_id = ana;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  insert into testimonios (comisionista_id, cliente, texto) values (ana, 'J. P.', 'Muy rápida y clara, recomendada') returning id into t;
  perform pg_temp.debe_fallar($q$insert into testimonios (comisionista_id, cliente, texto) values (mi_persona_id(), 'X', 'El mejor valuador')$q$,
    'row-level security', 'Un testimonio tampoco puede decir valuador');
  perform pg_temp.como(null);
  d := datos_tarjeta('xg', 'ana-prueba');
  perform pg_temp.igual((d->>'nivel')::integer || ' ' || jsonb_array_length(d->'servicios') || ' ' || jsonb_array_length(d->'testimonios'), '4 1 0'::text,
    'Élite = Socio Plus: servicios destacados; el testimonio pendiente no se ve');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select decidir_testimonio(%L, true, null)', t), 'Solo admin_org', 'Solo admin_org aprueba testimonios');
  perform pg_temp.como('xchel@arqosuv.com');
  perform decidir_testimonio(t, true, null);
  perform pg_temp.como(null);
  perform pg_temp.igual(jsonb_array_length(datos_tarjeta('xg', 'ana-prueba')->'testimonios'), 1, 'Aprobado: se publica');
  -- Si baja de nivel, lo extra se oculta (no se borra).
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = null where persona_id = ana;
  perform pg_temp.como(null);
  perform pg_temp.igual(jsonb_array_length(datos_tarjeta('xg', 'ana-prueba')->'testimonios'), 0, 'Al bajar de nivel se oculta');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from testimonios where id = t), 1::bigint, 'Pero no se borra');

  -- Contadores: visitas y WhatsApp, sin contar al propio comisionista.
  perform pg_temp.como(null);
  perform registrar_evento_tarjeta('xg', 'ana-prueba', 'visita');
  perform registrar_evento_tarjeta('xg', 'ana-prueba', 'visita');
  perform registrar_evento_tarjeta('xg', 'ana-prueba', 'whatsapp');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform registrar_evento_tarjeta('xg', 'ana-prueba', 'visita');
  perform pg_temp.sistema();
  perform pg_temp.igual((select visitas || ' ' || whatsapp from tarjeta_eventos where comisionista_id = ana and dia = hoy_mx()), '2 1'::text,
    'Cuenta visitas y clics (las suyas no)');
  update comisionistas set porcentaje_forzado = 28 where persona_id = ana;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select visitas || ' ' || whatsapp from mis_estadisticas_tarjeta(3) where mes = mes_de(hoy_mx())), '2 1'::text,
    'Socio o más: ve sus estadísticas por mes');

  -- Administración: pausar, despublicar; inactivo → no disponible.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select moderar_tarjeta(%L, 'despublicar', '')$q$, ana), 'motivo', 'Despublicar lleva motivo');
  perform moderar_tarjeta(ana, 'despublicar', 'Foto no adecuada');
  perform pg_temp.como(null);
  perform pg_temp.igual((datos_tarjeta('xg', 'ana-prueba')->>'disponible')::boolean, false, 'Despublicada: "no disponible"');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar('select publicar_mi_tarjeta(true)', 'despublicó', 'Él no la vuelve a publicar');
  perform pg_temp.como('xchel@arqosuv.com');
  perform moderar_tarjeta(ana, 'publicar', null);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform publicar_mi_tarjeta(false);
  perform pg_temp.como(null);
  perform pg_temp.igual((datos_tarjeta('xg', 'ana-prueba')->>'disponible')::boolean, false, 'Pausada por él: no disponible');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform publicar_mi_tarjeta(true);
  perform pg_temp.sistema();
  update membresias set activa = false where persona_id = ana and organizacion_id = xg;
  perform pg_temp.como(null);
  perform pg_temp.igual((datos_tarjeta('xg', 'ana-prueba')->>'disponible')::boolean, false, 'Comisionista inactivo: no disponible');
  perform pg_temp.sistema();
  update membresias set activa = true where persona_id = ana and organizacion_id = xg;
  update comisionistas set porcentaje_forzado = null where persona_id = ana;
  perform pg_temp.como(null);
  perform pg_temp.igual(datos_tarjeta('xg', 'no-existe'), null::jsonb, 'Una tarjeta que no existe: nada');
  perform pg_temp.debe_fallar('select count(*) from tarjetas', 'permission denied', 'Sin sesión no se lee la tabla');
end;
$$;

-- @@ Nota de independencia
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  gaby uuid := (select id from personas where correo = 'gaby@tasa.test');
  serv uuid;
  cod  text;
  v    integer;
  s    uuid;
  d    jsonb;
begin
  perform pg_temp.sistema();
  select codigo_referido into cod from comisionistas where persona_id = ana and organizacion_id = xg;
  update membresias set codigo_referido = 'GABNT7' where persona_id = gaby and organizacion_id = xg;
  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;

  perform pg_temp.como(null);
  d := datos_liga_cliente('xg', cod);
  perform pg_temp.igual(d->>'nota' like 'Tu solicitud se envía a un despacho de valuación independiente%'
                        and d->>'nota' like '%' || (d->>'con') || ' es un aliado comercial%'
                        and d->>'nota' like '%la cuenta a la que se paga.' and d->>'nota' not like '%comisión%',
    true, 'Liga de un comisionista: la nota completa, con su nombre');
  perform pg_temp.igual(datos_liga_cliente('xg', 'GABNT7')->>'nota', null::text, 'Liga del equipo: sin nota (es del despacho)');
  perform pg_temp.igual(datos_tarjeta('xg', 'ana-prueba')->>'nota' like 'Los servicios de valuación los presta un despacho independiente.%', true,
    'La tarjeta trae la nota corta');

  -- Versión y bitácora: cada cambio de texto sube la versión.
  perform pg_temp.sistema();
  select nota_version into v from ajustes where organizacion_id = xg;
  perform pg_temp.como('xchel@arqosuv.com');
  update ajustes set nota_pdf = 'Servicio recomendado por {nombre}, aliado comercial independiente.' where organizacion_id = xg;
  perform pg_temp.igual((select nota_version from ajustes where organizacion_id = xg), v, 'Guardar el mismo texto no sube la versión');
  update ajustes set nota_pdf = 'Recomendado por {nombre}, aliado comercial independiente.' where organizacion_id = xg;
  perform pg_temp.igual((select nota_version from ajustes where organizacion_id = xg), v + 1, 'Cambiar un texto sube la versión');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'ajustes' and despues->>'nota_pdf' like 'Recomendado por%') > 0, true,
    'Y queda en bitácora');
  update ajustes set nota_pdf = 'Servicio recomendado por {nombre}, aliado comercial independiente.' where organizacion_id = xg;

  -- La solicitud por liga de un comisionista guarda la versión que vio el cliente.
  insert into solicitudes (organizacion_id, comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
  values (xg, ana, 'cotizacion', 'liga_cliente', serv, 'Calle Nota 1', 'Cliente Nota') returning id into s;
  perform pg_temp.igual((select nota_version from solicitudes where id = s), (select nota_version from ajustes where organizacion_id = xg),
    'La solicitud anota la versión de la nota');
  perform pg_temp.igual((select pdf from notas_de_solicitud(s)), 'Servicio recomendado por ' || (select nombre_visible(p) from personas p where p.id = ana)
    || ', aliado comercial independiente.', 'El pie del PDF con el nombre del comisionista');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from notas_de_solicitud(s)), 0::bigint, 'El comisionista no lee las notas por la función');
  perform pg_temp.sistema();
  delete from solicitudes where id = s;
end;
$$;

-- @@ Pagos por entregar
do $$
declare
  xg     uuid := pg_temp.xg();
  ana    uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  serv   uuid;
  cuenta uuid;
  s      uuid;
  p      uuid;
begin
  perform pg_temp.sistema();
  perform pg_temp.igual(sumar_dias_habiles('2026-11-13', 2), '2026-11-18'::date, 'Días hábiles: brinca el fin de semana y el 3er lunes de noviembre');
  perform pg_temp.igual(sumar_dias_habiles('2026-12-24', 2), '2026-12-29'::date, 'Días hábiles: brinca el 25 de diciembre');
  perform pg_temp.igual(es_dia_inhabil('2026-02-02') and es_dia_inhabil('2026-03-16') and es_dia_inhabil('2030-10-01')
                        and not es_dia_inhabil('2026-10-01'), true, 'Feriados de la LFT (1 de octubre solo cada seis años)');

  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;
  select id into cuenta from cuentas_receptoras where organizacion_id = xg limit 1;
  insert into solicitudes (organizacion_id, comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
  values (xg, ana, 'cotizacion', 'portal', serv, 'Calle Entrega 1', 'Cliente Entrega') returning id into s;
  perform pg_temp.cotizar_y_aceptar(s, cuenta, 'fijo', 3000);

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$insert into pagos (solicitud_id, via, monto, fecha_pago, nota, reportado_por, recibio_asesor)
    values (%L, 'aviso', 3000, hoy_mx(), 'Me pagó', %L, true)$q$, s, ana), 'comprobante de la transferencia', 'Lo recibí yo: no basta un aviso');
  insert into pagos (solicitud_id, via, monto, fecha_pago, recibido_por, reportado_por, recibio_asesor)
  -- 40 días antes: la fecha en cuenta sale del reloj real (entregado_en = now()); con -10 coincidía con el día real
  -- (25-nov-2026) y la prueba de "no con la del cobro" fallaba ese día.
  values (s, 'efectivo', 3000, hoy_mx() - 40, 'Ana', ana, true) returning id into p;
  perform pg_temp.sistema();
  perform pg_temp.igual((select entregar_antes from pagos where id = p), sumar_dias_habiles(hoy_mx() - 40, 2),
    'Lo recibí yo: queda por entregar en 2 días hábiles');

  perform pg_temp.sistema();
  perform alertar_entregas_vencidas();
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s and tipo = 'pago_por_entregar' and resuelta_en is null), 1::bigint,
    'Vencido: alerta para admin y finanzas');
  perform alertar_entregas_vencidas();
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s and tipo = 'pago_por_entregar'), 1::bigint, 'Una sola alerta por trabajo');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s and tipo = 'pago_por_entregar'), 1::bigint, 'Finanzas la ve');

  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.debe_fallar(format('select marcar_pago_entregado(%L, null)', p), 'no es tuyo', 'Otro comisionista no la entrega');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select marcar_pago_entregado(%L, null)', p), 'comprobante del depósito', 'Entregar pide el comprobante');
  perform marcar_pago_entregado(p, xg || '/' || ana || '/deposito.pdf');
  perform pg_temp.debe_fallar(format('select marcar_pago_entregado(%L, %L)', p, xg || '/' || ana || '/otro.pdf'), 'Ya lo habías', 'Se entrega una vez');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s and tipo = 'pago_por_entregar' and resuelta_en is null), 0::bigint,
    'Al entregar, la alerta se resuelve');

  update pagos set estado = 'confirmado' where id = p;
  perform pg_temp.igual((select pagado_en from solicitudes where id = s), (select fecha_en_cuenta from pagos where id = p),
    'El trabajo se paga con la fecha en que llegó a la cuenta');
  perform pg_temp.igual((select pagado_en from solicitudes where id = s) <> (select fecha_pago from pagos where id = p), true, 'No con la del cobro al cliente');
end;
$$;

-- @@ Asignar comisionista y genera comisión
do $$
declare
  xg     uuid := pg_temp.xg();
  ana    uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  beto   uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  serv   uuid;
  cuenta uuid;
  s1     uuid;
  s2     uuid;
  c      uuid;
begin
  perform pg_temp.sistema();
  select id into serv from servicios where organizacion_id = xg and activo order by nombre limit 1;
  select id into cuenta from cuentas_receptoras where organizacion_id = xg limit 1;
  insert into solicitudes (organizacion_id, comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
  values (xg, ana, 'cotizacion', 'portal', serv, 'Calle Asignar 1', 'Cliente Asignar 1') returning id into s1;
  insert into solicitudes (organizacion_id, comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
  values (xg, ana, 'cotizacion', 'portal', serv, 'Calle Asignar 2', 'Cliente Asignar 2') returning id into s2;
  perform pg_temp.cotizar_y_aceptar(s1, cuenta, 'fijo', 2000);
  perform pg_temp.cotizar_y_aceptar(s2, cuenta, 'fijo', 2000);
  perform pg_temp.pagar(s1);
  -- s2 se pagó en octubre (cerrado): su comisión cae en el siguiente mes abierto.
  insert into pagos (solicitud_id, via, monto, fecha_pago, comprobante_ruta, reportado_por)
  select s2, 'comprobante', monto_total, '2026-10-15', xg || '/x/' || s2 || '.pdf', ana from solicitudes where id = s2;
  update pagos set estado = 'confirmado' where solicitud_id = s2 and estado = 'reportado';
  perform pg_temp.igual(mes_aprobado(xg, '2026-10-01'), true, 'Octubre está cerrado');

  -- Quién asigna.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select asignar_comisionista(%L, %L, %L)', s1, beto, 'x'), 'Solo admin_org', 'El comisionista no asigna');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select asignar_comisionista(%L, %L, %L)', s1, beto, 'x'), 'Solo admin_org', 'Finanzas, sin permiso, no asigna');
  perform pg_temp.como('xchel@arqosuv.com');
  update ajustes set finanzas_asigna = true where organizacion_id = xg;
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select asignar_comisionista(%L, %L, %L)', s1, beto, ''), 'motivo', 'Sin motivo no');
  perform pg_temp.debe_fallar(format('select asignar_comisionista(%L, %L, %L)', s1, ana, 'x'), 'ya es el del trabajo', 'Al mismo no');

  -- Mes abierto: a Ana se le borra y Beto la recibe como comisión normal.
  perform asignar_comisionista(s1, beto, 'Lo trajo Beto');
  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(tipo || ':' || (comisionista_id = beto), ',') from comisiones where solicitud_id = s1),
    'comision:true'::text, 'Mes abierto: la comisión pasa completa al nuevo');
  perform pg_temp.igual((select detalle from eventos_trabajo where solicitud_id = s1 and accion = 'asignar_comisionista'),
    (select nombre_visible(p) from personas p where p.id = ana) || ' → ' || (select nombre_visible(p) from personas p where p.id = beto),
    'Queda en el historial del trabajo');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from solicitudes where id = s1), 0::bigint, 'Ana ya no ve el trabajo');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from solicitudes where id = s1), 1::bigint, 'Beto sí');

  -- Mes del pago cerrado: Beto la recibe como ajuste en el siguiente cierre.
  perform pg_temp.como('xchel@arqosuv.com');
  perform asignar_comisionista(s2, beto, 'Corrección');
  perform pg_temp.sistema();
  perform pg_temp.igual((select tipo || ' ' || mes from comisiones where solicitud_id = s2 and comisionista_id = beto),
    'ajuste ' || mes_abierto_desde(xg, '2026-10-15'), 'Mes cerrado: entra como ajuste en el siguiente cierre');

  -- Si la del anterior ya se cerró, se le descuenta con un cargo; el tope no la cuenta dos veces.
  alter table comisiones disable trigger mes_cerrado;
  update comisiones set mes = '2026-10-01' where solicitud_id = s2 and comisionista_id = beto returning id into c;
  alter table comisiones enable trigger mes_cerrado;
  perform pg_temp.como('xchel@arqosuv.com');
  perform asignar_comisionista(s2, ana, 'Siempre fue de Ana');
  perform pg_temp.sistema();
  perform pg_temp.igual((select monto from comisiones where anula_id = c and tipo = 'cargo'),
    -(select monto from comisiones where id = c), 'Al anterior: cargo que anula su comisión cerrada');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s2 and comisionista_id = ana and tipo = 'ajuste'), 1::bigint,
    'Y Ana la recupera como ajuste');

  -- No genera comisión: se quita y no cuenta para nivel; regresa con su regla.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select marcar_genera_comision(%L, true, %L)', s1, 'x'), 'no se marcó', 'Reactivar algo que sí genera no aplica');
  perform marcar_genera_comision(s1, false, 'Ya estaba pactado distinto');
  perform pg_temp.sistema();
  perform pg_temp.igual((select comision_regla || ' ' || sin_comision_motivo from solicitudes where id = s1), 'ninguna Ya estaba pactado distinto'::text,
    'No genera comisión, con motivo');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s1), 0::bigint, 'Su comisión (mes abierto) se borra');
  perform pg_temp.como('xchel@arqosuv.com');
  perform marcar_genera_comision(s1, true, 'Sí aplica');
  perform pg_temp.sistema();
  perform pg_temp.igual((select comision_regla from solicitudes where id = s1), 'normal'::text, 'Regresa su regla');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = s1 and comisionista_id = beto), 1::bigint, 'Y su comisión');
  update ajustes set finanzas_asigna = false where organizacion_id = xg;
end;
$$;

-- @@ Traer trámite de Notion
do $$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  pre   text := (select prefijo_folio from organizaciones where id = pg_temp.xg());
  datos jsonb;
  s     uuid;
begin
  perform pg_temp.sistema();
  datos := jsonb_build_object(
    'folio', pre || '-2026-0987', 'externo_id', 'pagina-de-prueba-0987', 'etapa', 'Por asignar',
    'comisionista', ana, 'servicio', (select id from servicios where organizacion_id = xg and activo order by nombre limit 1),
    'marca', (select id from marcas where organizacion_id = xg limit 1),
    'cuenta', (select id from cuentas_receptoras where organizacion_id = xg limit 1),
    'cliente_nombre', 'Cliente Notion', 'direccion', 'Calle Notion 1', 'honorarios', 4500, 'aceptada', '2026-09-20',
    'motivo', 'Lo recomendó Ana', 'genera_comision', false, 'sin_comision_motivo', 'Ya estaba pactado');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select importar_tramite(%L)', datos), 'Solo admin_org', 'Finanzas sin permiso no trae');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select importar_tramite(%L)', datos || '{"folio": "XX-1"}'), 'El folio va así', 'Folio con formato');
  perform pg_temp.debe_fallar(format('select importar_tramite(%L)', datos || '{"externo_id": "demo-1"}'), 'Falta la página',
    'Fuera de DEMO no se simula la lectura');
  s := importar_tramite(datos);
  perform pg_temp.igual((select estado || ' ' || origen || ' ' || folio || ' ' || externo_id || ' ' || (comisionista_id = ana) || ' ' || comision_regla
                           from solicitudes where id = s),
    'tramite importado ' || pre || '-2026-0987 pagina-de-prueba-0987 true ninguna', 'Se crea ligado a esa página, con su folio y su comisionista');
  perform pg_temp.igual((select aceptada_en::date from solicitudes where id = s), '2026-09-20'::date, 'Con la fecha de aceptación de Notion');
  perform pg_temp.debe_fallar(format('select importar_tramite(%L)', datos), 'ya está en Tasa', 'El mismo folio dos veces no');
  perform pg_temp.debe_fallar(format('select importar_tramite(%L)', datos || jsonb_build_object('folio', pre || '-2026-0988')),
    'ya está en Tasa', 'La misma página con otro folio tampoco');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from reclamar_por_crear(pg_temp.notion_xg()) where solicitud_id = s), 0::bigint,
    'El conector no le crea otra página');
end;
$$;

-- @@ Solicitado por en Notion
do $$
declare
  xg   uuid := pg_temp.xg();
  k    uuid := pg_temp.notion_xg();
  beto uuid := (select id from personas where correo = 'xchel+beto@arqosuv.com');
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  s    uuid := (select id from solicitudes where externo_id = 'pagina-de-prueba-0987');
  sin  uuid;
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select externo_solicitado_pendiente from solicitudes where id = s), true,
    'Traído de Notion: queda pendiente escribir su comisionista en "Solicitado por"');
  perform pg_temp.igual((select nombre from por_actualizar_solicitado_afuera(k) where solicitud_id = s),
    (select nombre_visible(p) from personas p where p.id = ana), 'Con el nombre para mostrar del comisionista');
  perform registrar_solicitado_afuera(k, s, null);
  perform pg_temp.igual((select externo_solicitado_pendiente from solicitudes where id = s), false, 'Escrito: deja de estar pendiente');
  perform pg_temp.igual((select count(*) from eventos_trabajo where solicitud_id = s and accion = 'notion_solicitado'), 1::bigint,
    'Y queda en el historial del trabajo');

  -- Cambiar el comisionista lo vuelve a marcar; si Notion falla, alerta y no se reintenta.
  perform pg_temp.como('xchel@arqosuv.com');
  perform asignar_comisionista(s, beto, 'Lo atiende Beto');
  perform pg_temp.sistema();
  perform pg_temp.igual((select nombre from por_actualizar_solicitado_afuera(k) where solicitud_id = s),
    (select nombre_visible(p) from personas p where p.id = beto), 'Al cambiar comisionista se vuelve a escribir');
  perform registrar_solicitado_afuera(k, s, 'la página ya no existe');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s and tipo = 'externo_solicitado' and resuelta_en is null), 1::bigint,
    'Si falla: alerta para admin_org');
  perform pg_temp.igual((select count(*) from por_actualizar_solicitado_afuera(k) where solicitud_id = s), 0::bigint, 'Y no se reintenta');
  perform pg_temp.igual((select comisionista_id from solicitudes where id = s), beto, 'El cambio en Tasa no se bloquea');

  -- Sin página en Notion no hay nada que escribir.
  select id into sin from solicitudes where organizacion_id = xg and externo_id is null and comisionista_id = ana and estado = 'tramite' limit 1;
  perform pg_temp.como('xchel@arqosuv.com');
  perform asignar_comisionista(sin, beto, 'Prueba sin página');
  perform pg_temp.sistema();
  perform pg_temp.igual((select externo_solicitado_pendiente from solicitudes where id = sin), false, 'Sin página: no queda pendiente');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select registrar_solicitado_afuera(%L, %L, null)', k, s), 'Solo admin_org', 'Finanzas no registra lecturas del conector');
  perform pg_temp.sistema();
end;
$$;

-- @@ Tarjeta de presentación
do $$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  ids   uuid[] := '{}';
  una   uuid;
  i     integer;
  n     integer;
  d     jsonb;
  foto  text;
begin
  perform pg_temp.sistema();
  -- Élite: todo disponible.
  update comisionistas set porcentaje_forzado = 25, elite_vence = null where persona_id = ana and organizacion_id = xg;
  foto := xg || '/' || ana || '/' || gen_random_uuid() || '.jpg';

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(mi_nivel_tarjeta(), 4, 'Élite cuenta como Socio Plus');
  -- Redes: solo ligas de esa red.
  perform pg_temp.debe_fallar($q$select guardar_mis_redes(null, 'https://facebook.com/ana', null, null, null, true)$q$,
    'Instagram', 'Instagram solo acepta ligas de Instagram');
  perform pg_temp.debe_fallar($q$select guardar_mis_redes(null, null, null, null, 'javascript:alert(1)', true)$q$,
    'sitio web', 'El sitio web debe ser una liga');
  perform guardar_mis_redes('https://www.facebook.com/ana.asesora', 'https://instagram.com/ana', 'https://www.tiktok.com/@ana',
                            'https://mx.linkedin.com/in/ana', 'https://ana-inmuebles.mx', false);

  -- Mis servicios: sin palabras prohibidas, enlace válido.
  perform pg_temp.debe_fallar($q$select guardar_mi_servicio(null, 'Perito en avalúos', null, 'casa', null)$q$,
    'no puede decir', 'Un servicio no puede decir perito');
  perform pg_temp.debe_fallar($q$select guardar_mi_servicio(null, 'Asesoría', 'Te ayudo con MGP', 'casa', null)$q$,
    'no puede decir', 'Ni nombrar las marcas en la descripción');
  perform pg_temp.debe_fallar($q$select guardar_mi_servicio(null, 'Asesoría', null, 'casa', 'ftp://x')$q$,
    'liga completa', 'El enlace es una liga https');
  for i in 1..7 loop
    ids := ids || guardar_mi_servicio(null, 'Servicio ' || i, 'Descripción ' || i, 'llave', case when i = 1 then 'https://ana-inmuebles.mx/s1' end);
  end loop;
  perform guardar_mi_inmueble(null, 'Casa en Juriquilla', 'venta', 3500000, 'Juriquilla', foto, null);
  perform pg_temp.debe_fallar($q$select guardar_mi_inmueble(null, 'Depa', 'renta', null, 'Centro', 'otra/ruta.jpg', null)$q$,
    'foto', 'El inmueble pide su foto, en su carpeta');

  -- El orden que eligió manda.
  perform ordenar_mi_tarjeta('servicio', array[ids[7], ids[1], ids[2], ids[3], ids[4], ids[5], ids[6]]);
  perform pg_temp.como(null);
  d := datos_tarjeta('xg', 'ana-prueba');
  perform pg_temp.igual(jsonb_array_length(d->'mis_servicios') || ' ' || (d->'mis_servicios'->0->>'titulo') || ' ' || jsonb_array_length(d->'inmuebles'),
    '7 Servicio 7 1'::text, 'Socio Plus: todos sus servicios, en su orden, y el portafolio');
  perform pg_temp.igual((d->>'despacho_arriba')::boolean || ' ' || (d->'redes'->>'instagram'), 'false https://instagram.com/ana'::text,
    'Las redes y el bloque del despacho abajo');
  perform pg_temp.igual(d->'inmuebles'->0 ? 'direccion', false, 'El inmueble no trae dirección');

  -- Clics: por servicio e inmueble; lo oculto no cuenta.
  perform registrar_clic_tarjeta('xg', 'ana-prueba', ids[1]);
  perform registrar_clic_tarjeta('xg', 'ana-prueba', ids[1]);
  perform registrar_clic_tarjeta('xg', 'ana-prueba', (d->'inmuebles'->0->>'id')::uuid);
  perform registrar_clic_tarjeta('xg', 'ana-prueba', gen_random_uuid());
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select este_mes from mis_clics_tarjeta() where id = ids[1]), 2::bigint, 'Clics por servicio propio');
  perform pg_temp.igual((select sum(este_mes) from mis_clics_tarjeta() where tipo = 'inmueble'), 1::numeric, 'Y por inmueble');

  -- Moderación: solo admin_org, con motivo.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select moderar_elemento_tarjeta(%L, %L, true, %L)', 'servicio', ids[2], 'x'), 'Solo admin_org',
    'Finanzas no modera');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select moderar_elemento_tarjeta(%L, %L, true, %L)', 'servicio', ids[2], ''), 'motivo', 'Ocultar pide motivo');
  perform moderar_elemento_tarjeta('servicio', ids[2], true, 'Promete resultados que no puede garantizar');
  perform pg_temp.como(null);
  perform pg_temp.igual(jsonb_array_length(datos_tarjeta('xg', 'ana-prueba')->'mis_servicios'), 6, 'Lo oculto por Administración no se ve');
  perform registrar_clic_tarjeta('xg', 'ana-prueba', ids[2]);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select oculto_motivo from tarjeta_servicios where id = ids[2]), 'Promete resultados que no puede garantizar'::text,
    'Él ve el motivo');
  perform pg_temp.igual((select este_mes from mis_clics_tarjeta() where id = ids[2]), 0::bigint, 'Un clic en algo oculto no cuenta');

  -- Si baja de nivel, lo que excede se oculta (no se borra) y no puede agregar más.
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = null where persona_id = ana and organizacion_id = xg;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  n := mi_nivel_tarjeta();
  i := limite_tarjeta(n, 'inmueble');
  perform pg_temp.como(null);
  d := datos_tarjeta('xg', 'ana-prueba');
  perform pg_temp.igual(jsonb_array_length(d->'mis_servicios'), least(6, case when n <= 1 then 3 when n <= 3 then 6 else 30 end),
    'Al bajar de nivel solo se ven los que caben');
  perform pg_temp.igual(jsonb_array_length(d->'inmuebles'), least(1, i), 'El portafolio, según su nivel');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from tarjeta_servicios where comisionista_id = ana and organizacion_id = xg), 7::bigint,
    'Nada se borró');
  if n < 4 then
    perform pg_temp.como('xchel+ana@arqosuv.com');
    perform pg_temp.debe_fallar($q$select guardar_mi_servicio(null, 'Otro más', null, 'casa', null)$q$, 'hasta', 'Y no puede agregar más');
  end if;

  -- Borrar regresa la foto (para quitarla del bucket).
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = 25 where persona_id = ana and organizacion_id = xg;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(borrar_de_mi_tarjeta('inmueble', (select id from tarjeta_inmuebles where foto_ruta = foto)), foto, 'Borrar el inmueble regresa su foto');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar('select count(*) from tarjeta_servicios', 'permission denied', 'Sin sesión no se lee la tabla');
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = null where persona_id = ana and organizacion_id = xg;
end;
$$;

-- @@ Perfil del aliado
do $$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  topo  uuid;
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from perfiles where organizacion_id = xg), 7::bigint, 'Cada organización nace con 7 perfiles');
  perform pg_temp.igual((select p.nombre from comisionistas c join perfiles p on p.id = c.perfil_id
                          where c.persona_id = ana and c.organizacion_id = xg), 'Asesor inmobiliario', 'Por omisión: Asesor inmobiliario');
  select id into topo from perfiles where organizacion_id = xg and nombre = 'Topógrafo';
  insert into tarjetas (organizacion_id, comisionista_id, estado) values (xg, ana, 'publicada')
  on conflict (organizacion_id, comisionista_id) do update set estado = 'publicada';

  -- Las palabras prohibidas no tocan la topografía.
  perform pg_temp.igual(palabra_prohibida('Levantamiento topográfico, deslinde, subdivisión y fusión de predios, plano con curvas de nivel'),
    null::text, 'Los términos de topografía pasan');
  perform pg_temp.igual(palabra_prohibida('Topógrafo perito'), 'perito', 'Perito sigue prohibido');

  -- El comisionista elige de la lista: la tarjeta lo dice.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(guardar_mi_perfil(topo, null), 'listo', 'Elige Topógrafo');
  perform pg_temp.como(null);
  perform pg_temp.igual(datos_tarjeta('xg', 'ana-prueba')->>'perfil', 'Topógrafo', 'La tarjeta dice su perfil');
  perform pg_temp.igual(datos_tarjeta('xg', 'ana-prueba')->>'nota' like '%es aliado comercial y no realiza los avalúos.', true,
    'La nota de la tarjeta dice aliado comercial');

  -- "Otro": queda por aprobar y la tarjeta sigue con el anterior.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select guardar_mi_perfil(null, 'Valuadora certificada')$q$, 'no puede decir', '"Otro" sin palabras prohibidas');
  perform pg_temp.debe_fallar($q$select guardar_mi_perfil(null, '  ')$q$, 'Elige tu perfil', 'Sin perfil no se guarda');
  perform pg_temp.igual(guardar_mi_perfil(null, 'arquitecto'), 'listo', 'Si "Otro" ya está en la lista, se elige directo');
  perform pg_temp.igual(guardar_mi_perfil(null, 'Corredor   de seguros'), 'pendiente', '"Otro" queda por aprobar');
  perform pg_temp.como(null);
  perform pg_temp.igual(datos_tarjeta('xg', 'ana-prueba')->>'perfil', 'Arquitecto', 'Mientras tanto, la tarjeta sigue con el anterior');
  perform pg_temp.sistema();
  perform pg_temp.igual((select mensaje from alertas where organizacion_id = xg and tipo = 'perfil_por_aprobar' and codigo = ana::text
                          and resuelta_en is null) like '%pide el perfil "Corredor de seguros"%', true, 'Llega la alerta a admin_org');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform guardar_mi_perfil(null, 'Corredor inmobiliario');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where tipo = 'perfil_por_aprobar' and codigo = ana::text and resuelta_en is null),
    1::bigint, 'Pedir otro cambia la misma alerta, no abre otra');

  -- Solo admin_org decide; rechazar pide motivo.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select decidir_perfil(%L, true, null)$q$, ana), 'Solo admin_org', 'El comisionista no se aprueba solo');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select decidir_perfil(%L, false, ' ')$q$, ana), 'motivo', 'Rechazar pide motivo');
  perform decidir_perfil(ana, false, 'Escribe tu profesión, no tu puesto');
  perform pg_temp.sistema();
  perform pg_temp.igual((select perfil_rechazo from comisionistas where persona_id = ana and organizacion_id = xg),
    '"Corredor inmobiliario": Escribe tu profesión, no tu puesto', 'El comisionista ve qué se rechazó y por qué');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'perfil_por_aprobar' and codigo = ana::text and resuelta_en is null),
    0::bigint, 'Decidir cierra la alerta');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform guardar_mi_perfil(null, 'Gestor de trámites catastrales');
  perform pg_temp.sistema();
  perform pg_temp.igual((select perfil_rechazo from comisionistas where persona_id = ana and organizacion_id = xg), null::text,
    'Pedir de nuevo borra el rechazo anterior');
  perform pg_temp.como('xchel@arqosuv.com');
  perform decidir_perfil(ana, true, null);
  perform pg_temp.como(null);
  perform pg_temp.igual(datos_tarjeta('xg', 'ana-prueba')->>'perfil', 'Gestor de trámites catastrales', 'Aprobado, la tarjeta lo dice');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'comisionistas' and motivo like 'Perfil aprobado:%') > 0, true,
    'Queda en bitácora');

  -- admin_org le pone uno de la lista; un perfil en uso no se borra.
  perform pg_temp.como('xchel@arqosuv.com');
  perform poner_perfil(ana, (select id from perfiles where organizacion_id = xg and nombre = 'Asesor inmobiliario'));
  perform pg_temp.como(null);
  perform pg_temp.igual(datos_tarjeta('xg', 'ana-prueba')->>'perfil', 'Asesor inmobiliario', 'Admin le regresa el perfil de la lista');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$delete from perfiles where id = %L$q$,
    (select id from perfiles where organizacion_id = xg and nombre = 'Asesor inmobiliario')), 'foreign key', 'Un perfil en uso no se borra');
  perform pg_temp.debe_fallar($q$insert into perfiles (nombre) values ('Perito topógrafo')$q$, 'no puede decir', 'El catálogo tampoco dice perito');
  insert into perfiles (nombre) values ('Paisajista');
  perform pg_temp.debe_fallar($q$insert into perfiles (nombre) values ('paisajista')$q$, 'duplicate', 'Sin nombres repetidos');

  -- Solo admin_org escribe el catálogo; el comisionista lo lee.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from perfiles) >= 8, true, 'El comisionista lee el catálogo');
  perform pg_temp.debe_fallar($q$insert into perfiles (nombre) values ('Inventado')$q$, 'row-level security', 'Pero no lo escribe');
  perform pg_temp.sistema();
end;
$$;

-- @@ Comisiones en Notion
do $$
declare
  xg   uuid := pg_temp.xg();
  k    uuid := pg_temp.notion_xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  m    date := '2031-01-01';
  q    uuid;
  s    uuid;
  o    uuid;
  pen  uuid;
  pago uuid;
  pag  text := 'ab12cd34ef56ab12cd34ef56ab12cd34';
begin
  perform pg_temp.sistema();
  update conectores set activo = false where organizacion_id = xg and id <> k;
  update conectores set activo = true where id = k;
  q := pg_temp.comisionista('Ref Notion', ana);
  s := pg_temp.pagado(q, 10000, m);
  update solicitudes set externo_id = 'pagina-comision-1' where id = s;
  perform pg_temp.igual((select externo_comision_pendiente from solicitudes where id = s), false, 'Sin comisión todavía: nada pendiente');

  -- 1. Comisión directa: al quedar pagado (nace la comisión) queda pendiente; sin página, alerta.
  insert into comisiones (comisionista_id, solicitud_id, tipo, base, porcentaje, monto, mes, nota)
  values (q, s, 'comision', 10000, 10, 1000, m, 'Prueba Notion');
  perform pg_temp.igual((select monto from por_actualizar_comision_afuera(k) where solicitud_id = s), 1000.00::numeric,
    'Ext Comisión: el 10 % de su nivel');
  perform pg_temp.igual((select pagina from por_actualizar_comision_afuera(k) where solicitud_id = s), null::text, 'Sin página ligada');
  perform registrar_comision_afuera(k, s, 1000, null);
  perform pg_temp.igual((select externo_comision_pendiente from solicitudes where id = s), false, 'Escrita: deja de estar pendiente');
  perform pg_temp.igual((select count(*) from eventos_trabajo where solicitud_id = s and accion = 'notion_comision'), 1::bigint, 'Queda en el historial');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_sin_pagina' and codigo = q::text and resuelta_en is null), 1::bigint,
    'Sin "Página en Notion": se escribe el monto y sale alerta');
  perform pg_temp.igual((select mensaje like 'Comisionista sin página de Notion: ' || (select nombre from personas where id = q) || '. %'
                           from alertas where tipo = 'notion_sin_pagina' and codigo = q::text and resuelta_en is null), true,
    '0084: la alerta dice "Comisionista sin página de Notion: [nombre]" (así sale en Hoy)');

  -- Ligarla (solo admin_org) cierra la alerta; un ajuste vuelve a escribir el monto.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select ligar_pagina_notion(%L, %L, %L)', q, pag, 'Ref'), 'Solo admin_org', 'El comisionista no se liga solo');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select ligar_pagina_notion(%L, %L, %L)', q, 'no-es-pagina', 'Ref'), 'no es una página', 'Solo ids de Notion');
  perform ligar_pagina_notion(q, 'AB12CD34-EF56-AB12-CD34-EF56AB12CD34', 'Ref Notion');
  perform pg_temp.sistema();
  perform pg_temp.igual((select notion_pagina from comisionistas where persona_id = q), pag, 'Se guarda sin guiones');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_sin_pagina' and codigo = q::text and resuelta_en is null), 0::bigint,
    'Ligarla cierra la alerta');
  insert into comisiones (comisionista_id, solicitud_id, tipo, monto, mes, nota) values (q, s, 'ajuste', -200, m, 'Tope de 30 %');
  perform pg_temp.igual((select monto || ' ' || pagina from por_actualizar_comision_afuera(k) where solicitud_id = s), '800.00 ' || pag,
    'Un ajuste cambia el monto, ya con la relación');
  perform registrar_comision_afuera(k, s, 800, 'la página ya no existe');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = s and tipo = 'externo_comision' and resuelta_en is null), 1::bigint,
    'Si Notion falla: alerta y no se reintenta');
  perform pg_temp.igual((select count(*) from por_actualizar_comision_afuera(k) where solicitud_id = s), 0::bigint, 'Ya no está pendiente');
  insert into comisiones (comisionista_id, solicitud_id, tipo, monto, mes, nota) values (q, s, 'cargo', -900, m, 'Cancelado');
  perform pg_temp.igual((select monto from por_actualizar_comision_afuera(k) where solicitud_id = s), 0.00::numeric,
    'Cancelado: Ext Comisión 0, nunca negativa');
  perform registrar_comision_afuera(k, s, 0, null);

  -- 2. Bono de referido: SOLO al aprobar el cierre.
  insert into comisiones (comisionista_id, solicitud_id, tipo, base, porcentaje, monto, mes, nota)
  values (ana, s, 'referido', 10000, 3, 300, m, 'Bono de referidos');
  perform pg_temp.igual((select externo_ref_pendiente from solicitudes where id = s), false, 'El bono no se escribe antes del cierre');
  insert into cierres (organizacion_id, mes, estado) values (xg, m, 'preparado');
  update cierres set estado = 'aprobado', aprobado_en = now() where organizacion_id = xg and mes = m;
  perform pg_temp.igual((select monto || ' ' || beneficiario from por_actualizar_ref_afuera(k) where solicitud_id = s), '300.00 ' || ana,
    'Al aprobar el cierre: el bono que ese trabajo generó y para quién');
  perform registrar_ref_afuera(k, s, 300, null);
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_sin_pagina' and codigo = ana::text and resuelta_en is null), 1::bigint,
    'Quien refirió sin página: alerta');
  perform pg_temp.igual((select count(*) from eventos_trabajo where solicitud_id = s and accion = 'notion_referido'), 1::bigint, 'Queda en el historial');

  -- 3. Pago (día 10) → Cobros y Gastos, con el bono aparte; anularlo crea el movimiento en negativo.
  select id into o from origenes_pago where organizacion_id = xg order by orden limit 1;
  update origenes_pago set notion_cuenta = 'Scotiabank XG 4246' where id = o;
  insert into pendientes_comision (organizacion_id, comisionista_id, cierre_id, mes, monto)
  values (xg, ana, (select id from cierres where organizacion_id = xg and mes = m), m, 300) returning id into pen;
  insert into pagos_comision (organizacion_id, comisionista_id, fecha, monto, origen_id, documento, referencia)
  values (xg, ana, '2031-02-10', 300, o, 'ninguno', 'SPEI 77') returning id into pago;
  insert into aplicaciones_pago_comision (organizacion_id, pago_id, pendiente_id, monto) values (xg, pago, pen, 300);
  perform pg_temp.igual((select bono || ' ' || cuenta || ' ' || referencia from por_registrar_pagos_afuera(k) where pago_id = pago),
    '300.00 Scotiabank XG 4246 SPEI 77', 'El pago: su parte de bono y la cuenta de Notion del origen');
  perform registrar_pago_afuera(k, pago, array['p1'], null, null);
  perform pg_temp.igual((select externo_ids from pagos_comision where id = pago), array['p1'], 'Guarda la página creada');
  perform pg_temp.igual((select count(*) from por_registrar_pagos_afuera(k) where pago_id = pago), 0::bigint, 'Y no lo vuelve a escribir');
  update pagos_comision set estado = 'anulado', motivo_anulacion = 'Prueba' where id = pago;
  perform pg_temp.igual((select anular from por_registrar_pagos_afuera(k) where pago_id = pago), true, 'Anularlo queda pendiente en Notion');
  perform registrar_pago_afuera(k, pago, array['p2'], 'sin Cuenta', null);
  perform pg_temp.igual((select externo_ids from pagos_comision where id = pago), array['p1', 'p2'], 'Se suma la anulación');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_pago' and codigo = pago::text and resuelta_en is null), 1::bigint,
    'Escrito incompleto: alerta');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select registrar_comision_afuera(%L, %L, 1, null)', k, s), 'Solo admin_org', 'Finanzas no registra escrituras del conector');
  perform pg_temp.sistema();
end;
$$;

-- @@ Catálogo de herramientas
do $$
declare
  xg  uuid := pg_temp.xg();
  ana uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  nv  uuid;
begin
  perform pg_temp.sistema();
  -- Este catálogo es el de antes de 0100: ficha, checklist, contrato y acta apagados aquí (los prueba su propia sección).
  update herramientas set activa = false where organizacion_id = xg and clave in ('ficha_captacion', 'checklist_documentos', 'contrato_arrendamiento', 'acta_entrega');
  perform pg_temp.igual((select count(*) from herramientas where organizacion_id = xg), 12::bigint, 'Cada organización nace con sus herramientas (0100: ficha y checklist; 0101: contrato y acta)');
  perform pg_temp.igual((select string_agg(clave, ',' order by orden) from herramientas where organizacion_id = xg and activa), 'mi_tarjeta,para_tus_clientes,invitar,agenda',
    'Activas: Mi tarjeta, Para tus clientes, Invita y la Agenda (solo admin_org, 0091); la calculadora aún no');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select string_agg(clave, ',') from mis_herramientas()), 'mi_tarjeta,para_tus_clientes,invitar', 'El comisionista ve sus tres herramientas');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select string_agg(clave, ',') from mis_herramientas()), 'para_tus_clientes,invitar', 'Finanzas no ve Mi tarjeta (es de comisionistas)');
  update herramientas set activa = true where clave = 'calculadora_traslado';  -- RLS: no cambia nada
  perform pg_temp.sistema();
  perform pg_temp.igual((select activa from herramientas where organizacion_id = xg and clave = 'calculadora_traslado'), false, 'Y nada cambió');

  -- Activar la calculadora: la ven todos; el modo completo, solo los niveles marcados.
  perform pg_temp.como('xchel@arqosuv.com');
  update herramientas set activa = true where clave in ('calculadora_traslado', 'calculadora_traslado_completa');
  perform pg_temp.sistema();
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select string_agg(clave, ',' order by orden) from mis_herramientas()), 'para_tus_clientes,invitar,calculadora_traslado,calculadora_traslado_completa',
    'El equipo ve la calculadora y su modo completo');
  perform pg_temp.sistema();
  nv := coalesce((select nivel_id from niveles_mensuales where comisionista_id = ana and mes = mes_de(hoy_mx())),
                 (select nivel_id from calcular_nivel(xg, ana, mes_de(hoy_mx()))));
  update herramientas set niveles = array_remove((select array_agg(id) from niveles where organizacion_id = xg), nv)
   where organizacion_id = xg and clave = 'calculadora_traslado_completa';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select string_agg(clave, ',' order by orden) from mis_herramientas()), 'mi_tarjeta,para_tus_clientes,invitar,calculadora_traslado',
    'Un comisionista fuera de los niveles del modo completo solo ve la rápida');
  perform pg_temp.sistema();
  update herramientas set niveles = array[nv] where organizacion_id = xg and clave = 'calculadora_traslado_completa';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from mis_herramientas() where clave = 'calculadora_traslado_completa'), 1::bigint,
    'Con su nivel marcado, también la completa');
  perform pg_temp.sistema();
  update herramientas set niveles = '{}' where organizacion_id = xg and clave = 'calculadora_traslado_completa';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from mis_herramientas() where clave = 'calculadora_traslado_completa'), 0::bigint,
    'Lista de niveles vacía: ningún comisionista');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar('select count(*) from herramientas', 'permission denied', 'Sin sesión no se lee el catálogo');
  perform pg_temp.sistema();
  update herramientas set activa = false, niveles = null where organizacion_id = xg and clave like 'calculadora%';
  -- 0100 y 0101: vuelven a como las dejan las migraciones (las prueba su propia sección).
  update herramientas set activa = true where organizacion_id = xg and clave in ('ficha_captacion', 'checklist_documentos', 'contrato_arrendamiento', 'acta_entrega');
end;
$$;

-- @@ Portada pública
do $$
begin
  perform pg_temp.como(null);
  perform pg_temp.igual((select count(*) from organizaciones_con_alta() where slug = 'xg'), 1::bigint, 'Sin sesión: XG aparece para pedir el alta');
  perform pg_temp.igual((select count(*) from organizaciones_con_alta() where slug = 'demo'), 0::bigint, 'DEMO nunca aparece');
  perform pg_temp.debe_fallar('select count(*) from organizaciones', 'permission denied', 'Y la tabla sigue cerrada');
  perform pg_temp.sistema();
end;
$$;

-- @@ Calculadora de traslado
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  p    jsonb;
  c    uuid;
  s    uuid;
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(distinct clave) from parametros_fiscales where organizacion_id = xg), 12::bigint, 'Cada organización nace con sus 12 parámetros');
  perform pg_temp.igual((select (valor ->> 'Querétaro')::jsonb ->> 'tipo' from parametros_fiscales where organizacion_id = xg and clave = 'istd'), 'tarifa',
    'Con las tarifas de ISTD de las skills');

  -- Apagada: nadie la usa.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select parametros_traslado('2026-11-20')$q$, 'no está disponible', 'Calculadora apagada: no se leen los parámetros');
  perform pg_temp.sistema();
  update herramientas set activa = true, niveles = '{}' where organizacion_id = xg and clave in ('calculadora_traslado', 'calculadora_traslado_completa');
  update herramientas set niveles = null where organizacion_id = xg and clave = 'calculadora_traslado';

  -- Encendida: la rápida sí; la completa no para un nivel que no está en la lista.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  p := parametros_traslado('2026-11-20');
  perform pg_temp.igual((p ->> 'uma')::numeric, 117.31, 'Lee la UMA vigente a la fecha de firma');
  perform pg_temp.igual(jsonb_array_length(p -> 'avisos'), 1, 'Avisa que el INPC del mes anterior aún no está (se usa el último)');
  perform pg_temp.igual((parametros_traslado('2027-03-10') -> 'avisos') ->> 0, 'Tarifas de 2026; las de 2027 aún no se cargan.', 'Fecha de un año sin tarifas: aviso');
  c := guardar_calculo_traslado('rapida', '  Casa Juriquilla  ', 'Querétaro', 'C', '{"x": 1}', '{"totC": 100}');
  perform pg_temp.igual(guardar_calculo_traslado('completa', null, 'Querétaro', 'V', '{}', '{}'), null::uuid, 'La completa, solo con su nivel');
  perform pg_temp.igual((select referencia from calculos_traslado where id = c), 'Casa Juriquilla', 'Mis cálculos guarda la referencia limpia');

  -- Encargar el avalúo desde el cálculo: la solicitud queda ligada (las dos tienen que ser suyas).
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, inmueble_municipio, cliente_nombre, creado_por)
  values (ana, 'cotizacion', 'portal', (select id from servicios where organizacion_id = xg and activo order by orden limit 1),
          'Calle Calculadora 1', 'Querétaro', 'Cliente de la calculadora', ana)
  returning id into s;
  perform ligar_calculo_a_solicitud(s, c);
  perform pg_temp.igual((select calculo_traslado_id from solicitudes where id = s), c, 'La solicitud queda ligada a su cálculo');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.debe_fallar(format('select ligar_calculo_a_solicitud(%L, %L)', s, c), 'no es tuyo', 'Nadie liga un cálculo ajeno');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from calculos_traslado where id = c), 0::bigint, 'Nadie más ve mis cálculos');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from calculos_traslado where id = c), 0::bigint, 'Ni Administración');
  perform pg_temp.igual((select count(*) from usos_herramienta where persona_id = ana and herramienta = 'calculadora_traslado'), 1::bigint,
    'Administración sí ve el registro de uso');

  -- Editar parámetros: solo admin_org, con versión por vigencia; el cálculo toma la vigente a la fecha.
  perform guardar_parametro_fiscal('uma', '120.5', '2027-02-01');
  perform pg_temp.igual((parametros_traslado('2027-03-01') ->> 'uma')::numeric, 120.5, 'Firma después de la nueva vigencia: UMA nueva');
  perform pg_temp.igual((parametros_traslado('2026-12-01') ->> 'uma')::numeric, 117.31, 'Firma antes: la anterior');
  perform pg_temp.debe_fallar($q$select guardar_parametro_fiscal('uma', '-1', '2027-02-01')$q$, 'mayor que cero', 'Valores imposibles no');
  perform agregar_inpc('2026-10', 141.2);
  perform pg_temp.igual(((select valor from parametros_fiscales where organizacion_id = xg and clave = 'inpc') ->> '2026-10')::numeric, 141.2, 'Agregar un mes de INPC');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select agregar_inpc('2026-10', 1)$q$, 'Solo admin_org', 'El comisionista no cambia parámetros');
  perform pg_temp.igual((select count(*) from parametros_fiscales), 0::bigint, 'Ni los lee');

  -- Mantenimiento: borra lo de más de 90 días y avisa del INPC viejo.
  perform pg_temp.sistema();
  update calculos_traslado set creado_en = now() - interval '91 days' where id = c;
  update parametros_fiscales set actualizado_en = now() - interval '50 days' where organizacion_id = xg and clave = 'inpc';
  perform mantener_calculadora();
  perform pg_temp.igual((select count(*) from calculos_traslado where id = c), 0::bigint, 'A los 90 días el cálculo se borra');
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'parametros_fiscales' and codigo = 'inpc' and resuelta_en is null), 1::bigint,
    'INPC con más de 45 días: alerta a admin_org');
  perform pg_temp.como('xchel@arqosuv.com');
  perform agregar_inpc('2026-11', 141.9);
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'parametros_fiscales' and codigo = 'inpc' and resuelta_en is null), 0::bigint,
    'Agregar el mes la cierra');
  update herramientas set activa = false, niveles = null where organizacion_id = xg and clave like 'calculadora%';
end;
$$;

-- @@ Cupos de herramientas
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  nv   uuid;
  c    record;
  calc uuid;
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from cupos_herramienta where organizacion_id = xg), 20::bigint, 'Cupos iniciales: 5 niveles × Rápida, Completa, Mapa catastral y su PDF');
  perform pg_temp.igual((select cu.cantidad from cupos_herramienta cu join niveles n on n.id = cu.nivel_id
                          where cu.organizacion_id = xg and cu.herramienta = 'calculadora_traslado_completa' and n.nombre = 'Aliado'), 5, 'Completa Aliado: 5');
  perform pg_temp.igual((select niveles from herramientas where organizacion_id = xg and clave = 'calculadora_traslado_completa'), null::uuid[],
    'La Completa queda abierta a todos los niveles');
  update herramientas set activa = true where organizacion_id = xg and clave in ('calculadora_traslado', 'calculadora_traslado_completa');
  nv := nivel_del_mes(xg, ana, mes_mx(now()));
  update cupos_herramienta set cantidad = 2 where organizacion_id = xg and herramienta = 'calculadora_traslado' and nivel_id = nv;
  delete from usos_herramienta where persona_id = ana;

  -- Cada cálculo nuevo consume; al llegar al límite, no deja.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  select * into c from mi_cupo('calculadora_traslado');
  perform pg_temp.igual(c.limite || '/' || c.disponibles, '2/2', 'Te quedan 2 de 2');
  calc := guardar_calculo_traslado('rapida', null, 'Querétaro', 'C', '{}', '{}');
  perform guardar_calculo_traslado('rapida', null, 'Querétaro', 'C', '{}', '{}');
  perform pg_temp.igual((select disponibles from mi_cupo('calculadora_traslado')), 0, 'Usó los dos');
  perform pg_temp.igual(guardar_calculo_traslado('rapida', null, 'Querétaro', 'C', '{}', '{}'), null::uuid, 'Al límite no deja calcular');
  perform pg_temp.igual((select disponibles from mi_cupo('calculadora_traslado_completa')) > 0, true, 'La Completa lleva su propio cupo');
  perform pg_temp.debe_fallar($q$select liberar_cupo(mi_persona_id(), 'calculadora_traslado', 5, 'yo mismo')$q$, 'Solo admin_org', 'El comisionista no se libera solo');

  -- Pedir más: una alerta por mes; liberar la cierra y suma al cupo del mes.
  perform pedir_mas_cupo('calculadora_traslado');
  perform pedir_mas_cupo('calculadora_traslado');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'cupo_agotado' and codigo like ana || ':calculadora_traslado:%' and resuelta_en is null),
    1::bigint, 'Pedir más: una sola alerta abierta');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select liberar_cupo(%L, 'calculadora_traslado', 3, '  ')$q$, ana), 'motivo', 'Liberar pide motivo');
  perform liberar_cupo(ana, 'calculadora_traslado', 3, 'Cierre de varias operaciones');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where tipo = 'cupo_agotado' and codigo like ana || ':%' and resuelta_en is null), 0::bigint, 'Liberar cierra la alerta');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'extras_herramienta' and motivo like 'Cálculos extra: Cierre%'), 1::bigint, 'Con bitácora');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  select * into c from mi_cupo('calculadora_traslado');
  perform pg_temp.igual(c.extras || ' · ' || c.disponibles, '3 · 3', 'Se le liberaron 3 más este mes');

  -- Encargar el avalúo convierte el uso (para el reporte).
  perform pg_temp.sistema();
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, creado_por)
  values (ana, 'cotizacion', 'portal', (select id from servicios where organizacion_id = xg and activo order by orden limit 1), 'Calle Cupos 1', 'Cliente cupos', ana);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform ligar_calculo_a_solicitud((select id from solicitudes where cliente_nombre = 'Cliente cupos'), calc);
  perform pg_temp.sistema();
  perform pg_temp.igual((select solicitud_id is not null from usos_herramienta where calculo_id = calc), true, 'El uso queda convertido en solicitud');

  -- Mes nuevo: lo del mes pasado no cuenta.
  update usos_herramienta set creado_en = creado_en - interval '40 days' where persona_id = ana;
  update extras_herramienta set mes = mes_de((mes - interval '1 month')::date) where persona_id = ana;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select disponibles from mi_cupo('calculadora_traslado')), 2, 'El día 1 se reinicia');

  -- Equipo y administración: sin límite.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select limite from mi_cupo('calculadora_traslado')), null::integer, 'Finanzas: sin límite');
  perform pg_temp.sistema();
  update herramientas set activa = false where organizacion_id = xg and clave like 'calculadora%';
end;
$$;

-- @@ Dos admin_org
-- Alguien del equipo pasa a admin_org sobre su misma membresía (como Alex en XG):
-- conserva su código, pierde el bono, y los dos administradores ven y deciden lo mismo.
do $$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  alex  uuid;
  m     uuid;
  cod   text;
begin
  perform pg_temp.sistema();
  insert into personas (nombre, correo, organizacion_activa) values ('Alex Segundo Admin', 'xchel+alex@arqosuv.com', xg) returning id into alex;
  insert into membresias (persona_id, organizacion_id, rol, bono_referido, bono_referido_pct) values (alex, xg, 'equipo', true, 2)
  returning id, codigo_referido into m, cod;
  insert into auth.users (id, email) values (gen_random_uuid(), 'xchel+alex@arqosuv.com');

  -- El cambio, igual que en producción.
  perform set_config('tasa.motivo', 'Administrador de XG, autorizado por Xchel', true);
  update membresias set rol = 'admin_org', bono_referido = false, bono_referido_pct = null, bono_referido_hasta = null where id = m;
  perform set_config('tasa.motivo', '', true);
  perform pg_temp.igual((select count(*) from membresias where persona_id = alex), 1::bigint, 'Misma membresía, sin registro nuevo');
  perform pg_temp.igual((select codigo_referido from membresias where id = m), cod, 'Conserva su código de referido');
  perform pg_temp.igual((select (antes->>'rol') || ' → ' || (despues->>'rol') || ' · ' || motivo from bitacora
                          where tabla = 'membresias' and registro_id = m::text and accion = 'UPDATE' order by id desc limit 1),
    'equipo → admin_org · Administrador de XG, autorizado por Xchel', 'La bitácora guarda antes, después y motivo');
  perform pg_temp.igual(miembro_cobra_bono(xg, alex), false, 'admin_org no cobra bono de referido');

  perform pg_temp.como('xchel+alex@arqosuv.com');
  perform pg_temp.igual(soy_admin_org(), true, 'Entra como admin_org');
  perform pg_temp.igual(soy_super_plataforma(), false, 'Sin super_plataforma');
  perform pg_temp.debe_fallar(format($q$select poner_bono_referido_miembro(%L, true, 2, null)$q$, m), 'no lleva bono',
    'No se le puede volver a encender el bono');

  -- Una alerta para admin_org: la ven los dos y la decide cualquiera.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(guardar_mi_perfil(null, 'Corredora de seguros'), 'pendiente', 'Ana pide un perfil "Otro"');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'perfil_por_aprobar' and codigo = ana::text and resuelta_en is null),
    1::bigint, 'Xchel ve la alerta');
  perform pg_temp.como('xchel+alex@arqosuv.com');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'perfil_por_aprobar' and codigo = ana::text and resuelta_en is null),
    1::bigint, 'Alex ve la misma alerta');
  perform decidir_perfil(ana, true, null);
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'perfil_por_aprobar' and codigo = ana::text and resuelta_en is null),
    0::bigint, 'Lo que decide uno se cierra para los dos');
  perform pg_temp.sistema();
  perform pg_temp.igual((select perfil_otro from comisionistas where persona_id = ana and organizacion_id = xg), 'Corredora de seguros',
    'La aprobación del segundo admin_org vale');
  perform pg_temp.igual((select persona_id from bitacora where tabla = 'comisionistas' and motivo like 'Perfil aprobado%' order by id desc limit 1),
    alex, 'La bitácora dice cuál de los dos decidió');
end;
$$;

-- @@ Textos de invitación
-- Los mensajes de WhatsApp se editan en Ajustes: llevan {liga}, suben de versión y quedan en bitácora.
do $$
declare
  v integer;
begin
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select position('aliados comerciales' in texto_invitar) > 0 from ajustes), true,
    'El comisionista lee el texto de invitación por omisión');
  perform pg_temp.igual((select position('comision' in texto_invitar) = 0 from ajustes), true,
    'La invitación ya no habla de comisiones');
  update ajustes set texto_invitar = 'intruso {liga}';
  perform pg_temp.igual((select texto_invitar <> 'intruso {liga}' from ajustes), true, 'El comisionista no cambia el texto');

  perform pg_temp.como('xchel@arqosuv.com');
  v := (select textos_version from ajustes);
  update ajustes set contacto_soporte = contacto_soporte;
  perform pg_temp.igual((select textos_version from ajustes), v, 'Guardar otra cosa no sube la versión de los textos');
  update ajustes set texto_invitar = 'Únete a Tasa: {liga}';
  perform pg_temp.igual((select textos_version from ajustes), v + 1, 'Cambiar el texto sube la versión');
  perform pg_temp.igual((select textos_actualizados_en is not null from ajustes), true, 'Y anota cuándo');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'ajustes' and despues->>'texto_invitar' = 'Únete a Tasa: {liga}'),
    1::bigint, 'El cambio queda en bitácora');
  perform pg_temp.debe_fallar($q$update ajustes set texto_clientes = 'Sin liga'$q$, 'check', 'Sin {liga} no se guarda');
  perform pg_temp.debe_fallar(format('update ajustes set texto_invitar = %L', repeat('a', 495) || '{liga}'), 'check',
    'Más de 500 caracteres no se guarda');
end;
$$;

-- @@ Mapa catastral
-- 0059: el comisionista no lee propietarios ni por la API (sin GRANT), la ficha solo trae los campos de su
-- rol, ningún campo personal entra a ninguna tabla ni jsonb, kardex de cambios, cupos y fallas.
-- Lo que hace el servidor: escribir a nombre de quien tiene la sesión, con la llave de servicio (service_role).
create function pg_temp.cg(p_correo text, p_clave text, p_geo jsonb, p_lat numeric, p_lon numeric, p_caja numeric[],
                           p_datos jsonb, p_exp text, p_priv jsonb, p_modo text) returns void language plpgsql as $f$
declare
  v_org uuid;
  v_persona uuid;
begin
  perform set_config('role', 'postgres', true);
  v_org := pg_temp.xg();
  v_persona := (select id from personas where correo = p_correo);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform catastro_guardar(v_org, v_persona, p_clave, p_geo, p_lat, p_lon, p_caja, p_datos, p_exp, p_priv, p_modo);
  exception when others then
    perform pg_temp.como(p_correo);
    raise;
  end;
  perform pg_temp.como(p_correo);
end;
$f$;

create function pg_temp.falla(p_correo text, p_servicio text) returns void language plpgsql as $f$
declare
  v_org uuid;
  v_persona uuid;
begin
  perform set_config('role', 'postgres', true);
  v_org := pg_temp.xg();
  v_persona := (select id from personas where correo = p_correo);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform catastro_registrar_falla(v_org, v_persona, p_servicio);
  perform pg_temp.como(p_correo);
end;
$f$;

do $$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  nv    uuid;
  f     jsonb;
  geo   jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.59295],[-100.3923,20.5928]]]}';
  multi jsonb := '{"type":"MultiPolygon","coordinates":[[[[-100.3920,20.5928],[-100.39185,20.5928],[-100.39185,20.59292],[-100.3920,20.59292],[-100.3920,20.5928]]],[[[-100.3918,20.5928],[-100.39172,20.5928],[-100.39172,20.59286],[-100.3918,20.59286],[-100.3918,20.5928]]]]}';
  datos jsonb := '{"colonia":"Centro","ubicacion":"Calle 1, Centro","sup_terreno":350.5,"sup_construccion":280,"valor_terreno":1850000,"capa_area":350.4,"rppc_medid_colind":"Al norte 20 m"}';
  priv  jsonb := '{"propietarios":[{"nombre":"Propietaria Secreta","porcentaje":100,"origen":"catastro"}],"valor_operacion":2900000,"escritura":"123","notario":"Notaría 1","numero_contrato":"C-1"}';
  caja  numeric[] := array[20.5928, 20.59295, -100.3923, -100.3921];
begin
  -- Apagado: nadie lo usa.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select catastro_ficha('140100000000001')$q$, 'no está disponible', 'Apagado, el comisionista no consulta');
  perform pg_temp.sistema();
  update herramientas set activa = true where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  nv := nivel_del_mes(xg, ana, mes_mx(now()));
  update cupos_herramienta set cantidad = 2 where organizacion_id = xg and herramienta = 'mapa_catastral' and nivel_id = nv;
  perform pg_temp.igual((select cu.cantidad from cupos_herramienta cu join niveles n on n.id = cu.nivel_id
                          where cu.organizacion_id = xg and cu.herramienta = 'mapa_catastral' and n.nombre = 'Socio Plus'), null::integer,
    'Socio Plus: consultas sin límite');

  -- 0061: lo que el comisionista ve por omisión, igual en pantalla y en PDF.
  perform pg_temp.igual((select string_agg(campo, ',' order by campo) from catastro_campos_visibles
                          where organizacion_id = xg and rol = 'comisionista' and en_pantalla and en_pdf),
    'capa_area,indiviso,rppc_medid_colind,sup_construccion,sup_construccion_comun,sup_construccion_privativa,sup_terreno,sup_terreno_comun,sup_terreno_privativa,ubicacion,valor_catastral_total,valor_construccion,valor_terreno',
    'Comisionista por omisión: dirección, superficies, valores (terreno, construcción y total), medidas y colindancias, condominio y área del polígono');
  perform pg_temp.igual((select count(*) from catastro_campos_visibles where organizacion_id = xg and rol = 'comisionista' and en_pantalla <> en_pdf),
    0::bigint, 'Pantalla y PDF igual por omisión');
  perform pg_temp.igual((select count(*) from catastro_campos_visibles where organizacion_id = xg and rol = 'finanzas' and en_pantalla and en_pdf),
    (select cardinality(catastro_campos()))::bigint, 'Finanzas ve todos los campos, también el valor catastral total');

  -- Ana consulta un predio: se guarda, consume una consulta, y su ficha trae solo lo básico.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_impedimento(), null::text, 'Con cupo puede ir a IDECATQ');
  perform pg_temp.cg('xchel+ana@arqosuv.com', '140100000000001', geo, 20.592875, -100.3922, caja, datos, 'completo', priv, 'consulta');
  perform pg_temp.igual((select usados from mi_cupo('mapa_catastral')), 1, 'Una consulta completa cuenta en el cupo');
  f := catastro_ficha('140100000000001');
  perform pg_temp.igual(f->>'clave', '140100000000001', 'Ve la clave');
  perform pg_temp.igual(f->'geometria'->>'type', 'Polygon', 'Ve el polígono');
  perform pg_temp.igual((select string_agg(k, ',' order by k) from jsonb_object_keys(f->'campos') k), 'capa_area,rppc_medid_colind,sup_construccion,sup_terreno,ubicacion,valor_terreno',
    'El comisionista ve dirección, superficies, valores, medidas y colindancias y el área del polígono; no la colonia suelta');
  perform pg_temp.igual(f ? 'privados', false, 'El comisionista no recibe propietarios');
  perform pg_temp.igual((f->>'ve_medidas')::boolean, true, '0089: la ficha dice que el comisionista ve medidas (para las del polígono)');
  perform pg_temp.como('xchel@arqosuv.com');
  update catastro_campos_visibles set en_pantalla = false where rol = 'comisionista' and campo in ('rppc_medid_colind', 'rppc_medidas');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((catastro_ficha('140100000000001')->>'ve_medidas')::boolean, false, '0089: sin medidas en su configuración, tampoco las del polígono');
  perform pg_temp.como('xchel@arqosuv.com');
  update catastro_campos_visibles set en_pantalla = true where rol = 'comisionista' and campo = 'rppc_medid_colind';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(f::text like '%Propietaria Secreta%', false, 'El nombre del propietario no aparece en su ficha');

  -- Ni por la API directa: sin GRANT, ni select.
  perform pg_temp.debe_fallar($q$select * from catastro_propietarios$q$, 'permission denied', 'El comisionista no lee propietarios directo');
  perform pg_temp.debe_fallar($q$select * from catastro_predios$q$, 'permission denied', 'Nadie lee los predios directo (todo pasa por la ficha)');
  perform pg_temp.debe_fallar($q$select * from catastro_versiones$q$, 'permission denied', 'Ni el kardex');
  perform pg_temp.igual((select count(*) from catastro_campos_visibles), 0::bigint, 'El comisionista no ve la configuración de campos');
  -- Las tablas compartidas solo las escribe el servidor: por la API, ni guardar ni anotar fallas.
  perform pg_temp.debe_fallar(format($q$select catastro_guardar(%L, %L, '140100000000007', null, null, null, null, '{}', 'pendiente', null, 'consulta')$q$, xg, ana),
    'permission denied', 'El comisionista no llama catastro_guardar por la API');
  perform pg_temp.debe_fallar(format($q$select catastro_registrar_falla(%L, %L, 'mapa')$q$, xg, ana),
    'permission denied', 'Ni catastro_registrar_falla');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar(format($q$select catastro_guardar(%L, %L, '140100000000007', null, null, null, null, '{}', 'pendiente', null, 'consulta')$q$, xg, ana),
    'permission denied', 'Ni sin sesión');
  perform pg_temp.como('xchel+ana@arqosuv.com');

  -- Aunque admin_org le abra todos los campos por error, lo personal no está en los predios.
  perform pg_temp.como('xchel@arqosuv.com');
  update catastro_campos_visibles set en_pantalla = true where rol = 'comisionista';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  f := catastro_ficha('140100000000001');
  perform pg_temp.igual((f->'campos') ? 'colonia', true, 'Con la configuración abierta ve más campos…');
  perform pg_temp.igual(f ? 'privados' or f::text like '%Propietaria Secreta%' or f::text like '%2900000%', false,
    '…pero nunca propietarios ni operación');
  perform pg_temp.como('xchel@arqosuv.com');
  update catastro_campos_visibles set en_pantalla = (campo = any (catastro_campos_basicos())) where rol = 'comisionista';

  -- admin_org y finanzas ven todo, con propietario, operación y kardex.
  f := catastro_ficha('140100000000001');
  perform pg_temp.igual(f->'privados'->'propietarios'->0->>'nombre', 'Propietaria Secreta', 'admin_org ve al propietario');
  perform pg_temp.igual((f->'campos'->>'valor_terreno')::numeric, 1850000::numeric, 'admin_org ve los valores catastrales');
  perform pg_temp.igual((f->'campos') ? 'rppc_medid_colind', true, 'y las medidas y colindancias');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(catastro_ficha('140100000000001')->'privados'->>'valor_operacion', '2900000', 'Finanzas ve la operación');

  -- Lista blanca en la base: llaves fuera del catálogo o personales se rechazan, a cualquier profundidad.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select pg_temp.cg('xchel+ana@arqosuv.com', '140100000000009', null, null, null, null, %L, 'pendiente', null, 'consulta')$q$,
    '{"curp":"XXXX000000HQTXXX00"}'), 'lista blanca', 'CURP no entra');
  perform pg_temp.debe_fallar(format($q$select pg_temp.cg('xchel+ana@arqosuv.com', '140100000000009', null, null, null, null, %L, 'pendiente', null, 'consulta')$q$,
    '{"series_valor":[{"nivel":1,"rfc":"XAXX010101000"}]}'), 'lista blanca', 'RFC escondido en una lista no entra');
  perform pg_temp.debe_fallar(format($q$select pg_temp.cg('xchel+ana@arqosuv.com', '140100000000009', null, null, null, null, %L, 'pendiente', null, 'consulta')$q$,
    '{"inventado":"x"}'), 'lista blanca', 'Un campo que no está en el catálogo no entra');
  perform pg_temp.debe_fallar(format($q$select pg_temp.cg('xchel+ana@arqosuv.com', '140100000000009', null, null, null, null, '{}', 'completo', %L, 'consulta')$q$,
    '{"propietarios":[{"nombre":"X","telefono":"4420000000"}]}'), 'catastro_propietarios', 'Teléfono del propietario no entra');
  perform pg_temp.sistema();
  perform pg_temp.debe_fallar($q$insert into catastro_predios (clave, municipio, extra) values ('140100000000008', '14', '{"domicilio":"x"}')$q$,
    'check', 'Ni escribiendo directo en la tabla');
  perform pg_temp.debe_fallar($q$insert into catastro_versiones (clave, consultado_en, cambios, antes) values ('140100000000001', now(), '{}', '{"x":{"sexo":"M"}}')$q$,
    'check', 'Ni en el kardex');
  perform pg_temp.debe_fallar($q$insert into catastro_predios (clave, municipio, geometria) values ('140100000000008', '14', '{"type":"Point","coordinates":[1,2]}')$q$,
    'check', 'Solo Polygon o MultiPolygon');
  perform pg_temp.debe_fallar($q$insert into catastro_predios (clave, municipio) values ('140100000000008', '06')$q$,
    'check', 'El municipio son los dos primeros dígitos de la clave');
  -- Las tablas compartidas no tienen columnas de datos personales (la del propietario es aparte, por organización),
  -- y nada guardado trae llaves prohibidas.
  perform pg_temp.igual((select string_agg(table_name || '.' || column_name, ', ') from information_schema.columns
                          where table_schema = 'public' and table_name in ('catastro_predios', 'catastro_versiones')
                            and catastro_llave_prohibida(column_name)), null::text,
    'Ninguna columna de predios ni del kardex es de datos personales');
  perform pg_temp.igual((select count(*) from catastro_predios where not catastro_jsonb_limpio(extra) or not catastro_jsonb_limpio(geometria))
                        + (select count(*) from catastro_versiones where not catastro_jsonb_limpio(antes))
                        + (select count(*) from catastro_propietarios where not catastro_propietarios_validos(propietarios)), 0::bigint,
    'Nada guardado trae llaves prohibidas');

  -- Kardex: si cambia algo al actualizar, la versión anterior queda con su fecha; si no, nada.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.cg('xchel@arqosuv.com', '140100000000001', geo, 20.592875, -100.3922, caja, datos, 'completo', priv, 'actualizar');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from catastro_versiones where clave = '140100000000001'), 0::bigint, 'Sin cambios no hay versión');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.cg('xchel@arqosuv.com', '140100000000001', geo, 20.592875, -100.3922, caja, datos || '{"valor_terreno":1900000}', 'completo', priv, 'actualizar');
  perform pg_temp.sistema();
  perform pg_temp.igual((select cambios::text || ' ' || (antes->>'valor_terreno') from catastro_versiones where clave = '140100000000001'),
    '{valor_terreno} 1850000', 'La versión anterior guarda qué cambió y su valor');

  -- Expediente que falla: se guarda lo de la capa, pendiente, sin consumir; y no tapa uno completo.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.cg('xchel+ana@arqosuv.com', '140100000000002', multi, 20.59286, -100.3919, array[20.5928, 20.59292, -100.392, -100.39172], '{"capa_area":95.2}', 'pendiente', null, 'consulta');
  perform pg_temp.igual((select usados from mi_cupo('mapa_catastral')), 1, 'Una consulta fallida no cuenta');
  f := catastro_ficha('140100000000002');
  perform pg_temp.igual(f->>'expediente' || ' ' || (f->'geometria'->>'type') || ' ' || (f->'campos'->>'capa_area'), 'pendiente MultiPolygon 95.2',
    'Pendiente, con el MultiPolygon y el área de la capa');
  perform pg_temp.cg('xchel+ana@arqosuv.com', '140100000000001', geo, 20.592875, -100.3922, caja, '{"capa_area":351}', 'pendiente', null, 'consulta');
  f := catastro_ficha('140100000000001');
  perform pg_temp.igual(f->>'expediente' || ' ' || (f->'campos'->>'ubicacion') || ' ' || (f->'campos'->>'capa_area'), 'completo Calle 1, Centro 351',
    'Si el expediente falla, lo completo se conserva y solo se actualiza la capa');
  -- Condominio: el comisionista ve privativas e indiviso, no los valores.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.cg('xchel@arqosuv.com', '140100000000003', multi, 20.59286, -100.3919, array[20.5928, 20.59292, -100.392, -100.39172],
    '{"regimen":"CONDOMINIO","indiviso":12.5,"sup_terreno_privativa":60.1,"sup_construccion_comun":16.3,"valor_terreno_privativo":410000,"vatrct":3}',
    'completo', '{"propietarios":[]}', 'consulta');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select string_agg(k, ',' order by k) from jsonb_object_keys(catastro_ficha('140100000000003')->'campos') k),
    'indiviso,sup_construccion_comun,sup_terreno_privativa', 'Condominio: privativas, comunes e indiviso; valores privativos solo el equipo');

  -- Por punto: los guardados cuya caja contiene el punto.
  perform pg_temp.igual((select string_agg(clave, ',' order by clave) from catastro_candidatos(20.59285, -100.3922)), '140100000000001',
    'Por punto halla el predio guardado sin ir a IDECATQ');

  -- Cupo: con 2, a la segunda completa ya no deja ir a IDECATQ.
  perform pg_temp.cg('xchel+ana@arqosuv.com', '140100000000004', geo, null, null, null, '{"colonia":"X"}', 'completo', null, 'consulta');
  perform pg_temp.igual(catastro_impedimento(), 'Llegaste a tu límite de consultas del mes. Sube de nivel o pide más.', 'Sin cupo, no consulta');
  perform pg_temp.debe_fallar($q$select pg_temp.cg('xchel+ana@arqosuv.com', '140100000000005', null, null, null, null, '{}', 'completo', null, 'consulta')$q$,
    'límite', 'Ni guardando directo');
  perform pg_temp.igual(catastro_ficha('140100000000001') is not null, true, 'Lo guardado se sigue viendo sin cupo');

  -- Equipo y administración: sin límite, pero con tope de 200 al día.
  perform pg_temp.sistema();
  -- Hoy según hoy_mx() (las pruebas lo fijan), al mediodía de México.
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, creado_en)
  select xg, (select id from personas where correo = 'gaby@tasa.test'), 'mapa_catastral', 'consulta',
         (hoy_mx() + time '12:00') at time zone 'America/Mexico_City' from generate_series(1, 200);
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select limite from mi_cupo('mapa_catastral')), null::integer, 'Finanzas: sin límite mensual');
  perform pg_temp.igual(catastro_impedimento(), 'Llegaste al tope de seguridad de 200 consultas al día. Mañana se reinicia.', 'Tope de 200 al día');

  -- Fallas: 3 en una hora → una sola alerta para admin_org.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.falla('xchel+ana@arqosuv.com', 'mapa');
  perform pg_temp.falla('xchel+ana@arqosuv.com', 'expediente');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'catastro'), 0::bigint, 'Dos fallas no alertan');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.falla('xchel+ana@arqosuv.com', 'expediente');
  perform pg_temp.falla('xchel+ana@arqosuv.com', 'mapa');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'catastro' and resuelta_en is null), 1::bigint,
    'Tres o más en una hora: una sola alerta');

  -- Los predios de ejemplo de DEMO no los ve otra organización, y nadie los pisa.
  insert into catastro_predios (clave, municipio, demo) values ('149999990000009', '14', true);
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_ficha('149999990000009'), null::jsonb, 'XG no ve los predios de ejemplo');
  perform pg_temp.debe_fallar($q$select pg_temp.cg('xchel@arqosuv.com', '149999990000009', null, null, null, null, '{}', 'pendiente', null, 'consulta')$q$,
    'de ejemplo', 'Ni los sobrescribe');

  -- PDF (0060): los campos de PDF del rol; nunca propietario al comisionista; cupo por predio y mes; sin consultar la fuente.
  perform pg_temp.sistema();
  update cupos_herramienta set cantidad = 1 where organizacion_id = xg and herramienta = 'mapa_catastral_pdf' and nivel_id = nv;
  update catastro_campos_visibles set en_pdf = true where organizacion_id = xg and rol = 'comisionista';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  f := catastro_pdf('140100000000001');
  perform pg_temp.igual(f ? 'privados' or f::text like '%Propietaria Secreta%' or f::text like '%2900000%', false,
    'El PDF del comisionista nunca trae propietario ni operación, aunque se active por error');
  perform pg_temp.igual((f->'campos') ? 'colonia', true, 'El PDF sigue la columna PDF de la configuración');
  perform catastro_pdf('140100000000001');
  perform pg_temp.igual((select usados from mi_cupo('mapa_catastral_pdf')), 1, 'Bajar otra vez el PDF del mismo predio en el mes no cuenta');
  perform pg_temp.igual(catastro_pdf('140100000000003')->>'estado', '429', 'Con el cupo de PDF agotado no baja otro');
  perform pg_temp.igual(catastro_pdf('140100000000099')->>'estado', '404', 'Sin predio guardado no hay PDF (no consulta la fuente)');
  perform pg_temp.sistema();
  update catastro_campos_visibles set en_pdf = (campo = any (catastro_campos_basicos())) and campo <> 'ubicacion'
   where organizacion_id = xg and rol = 'comisionista';
  delete from usos_herramienta where herramienta = 'mapa_catastral_pdf';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(((catastro_pdf('140100000000001')->'campos') ? 'ubicacion') || '/' || ((catastro_ficha('140100000000001')->'campos') ? 'ubicacion'),
    'false/true', 'Pantalla y PDF se configuran por separado');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_pdf('140100000000001')->'privados'->'propietarios'->0->>'nombre', 'Propietaria Secreta', 'El PDF de admin_org sí lleva al propietario');
  perform pg_temp.igual((select limite from mi_cupo('mapa_catastral_pdf')), null::integer, 'Administración: PDF sin límite');

  perform pg_temp.sistema();
  update catastro_campos_visibles set en_pdf = (campo = any (catastro_campos_basicos())) where organizacion_id = xg and rol = 'comisionista';
  delete from catastro_predios where clave like '1401000000000%' or clave = '149999990000009';
  delete from usos_herramienta where herramienta = 'mapa_catastral';
  delete from alertas where tipo = 'catastro';
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Mapa catastral: mosaicos y datos del condominio
-- 0063: la ruta de mosaicos pregunta catastro_permiso_mosaico(). Con el mapa encendido para ellos, admin_org,
-- finanzas y equipo sí; comisionista y admin_marca nunca (403). Apagado para su rol: 'sin_herramienta' (403).
-- 600 por hora por persona (429). Los "Datos del condominio 1-4", solo el equipo aunque la configuración se abra.
do $$
declare
  xg    uuid := pg_temp.xg();
  eq    uuid;
  mar   uuid;
  f     jsonb;
  geo   jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.59295],[-100.3923,20.5928]]]}';
begin
  perform pg_temp.sistema();
  insert into personas (nombre, correo, organizacion_activa) values ('Equipo Mosaicos', 'xchel+equipo-mos@arqosuv.com', xg) returning id into eq;
  insert into membresias (persona_id, organizacion_id, rol) values (eq, xg, 'equipo');
  insert into auth.users (id, email) values (gen_random_uuid(), 'xchel+equipo-mos@arqosuv.com');
  insert into personas (nombre, correo, organizacion_activa) values ('Marca Mosaicos', 'xchel+marca-mos@arqosuv.com', xg) returning id into mar;
  insert into membresias (persona_id, organizacion_id, rol) values (mar, xg, 'admin_marca');
  insert into auth.users (id, email) values (gen_random_uuid(), 'xchel+marca-mos@arqosuv.com');

  -- Sin cupos de por medio (las secciones anteriores los dejaron bajos).
  update cupos_herramienta set cantidad = null where organizacion_id = xg and herramienta like 'mapa_catastral%';
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  -- Como hoy en producción: encendido solo para admin_org.
  update herramientas set activa = true, roles = array['admin_org'] where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'admin_org con el mapa: mosaicos sí');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'sin_herramienta', 'Finanzas sin el mapa encendido para su rol: 403 por la herramienta, no por el rol');

  -- Encendido para todos los roles: el equipo sí; comisionista y admin_marca, nunca.
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org', 'finanzas', 'admin_marca', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'Finanzas con el mapa encendido: mosaicos sí (200)');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'Equipo con el mapa encendido: mosaicos sí (200)');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'rol', 'Comisionista con el mapa encendido: 403 por el rol');
  perform pg_temp.como('xchel+marca-mos@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'rol', 'admin_marca con el mapa encendido: 403 por el rol');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar($q$select catastro_permiso_mosaico()$q$, 'permission denied', 'Sin sesión: ni la función');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select * from catastro_mosaicos$q$, 'permission denied', 'Nadie lee el conteo directo');

  -- 600 por hora por persona; el de otra persona no cuenta.
  perform pg_temp.sistema();
  update catastro_mosaicos set cantidad = 599 where persona_id = (select id from personas where correo = 'xchel@arqosuv.com');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'El mosaico 600 de la hora sí');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'limite', 'El 601: 429');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'El límite es por persona');
  perform pg_temp.sistema();
  update catastro_mosaicos set hora = hora - interval '1 hour' where persona_id = (select id from personas where correo = 'xchel@arqosuv.com');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'En la hora siguiente se reinicia');

  -- Datos del condominio 1-4: solo el equipo, aunque la configuración se los abra a comisionista y admin_marca.
  perform pg_temp.cg('xchel@arqosuv.com', '140100000000031', geo, 20.592875, -100.3922, array[20.5928, 20.59295, -100.3923, -100.3921],
    '{"indiviso":12.5,"cacoct":1,"vacopt":0,"vatrct":3,"vatrpt":4}', 'completo', '{"propietarios":[]}', 'consulta');
  perform pg_temp.sistema();
  update catastro_campos_visibles set en_pantalla = true, en_pdf = true where organizacion_id = xg and rol in ('comisionista', 'admin_marca');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  f := catastro_ficha('140100000000031');
  perform pg_temp.igual((f->'campos') ?| array['cacoct', 'vacopt', 'vatrct', 'vatrpt'], false, 'Comisionista: sin los datos del condominio 1-4, en pantalla…');
  perform pg_temp.igual((f->'campos') ? 'indiviso', true, '…pero sí el indiviso');
  perform pg_temp.igual((catastro_pdf('140100000000031')->'campos') ?| array['cacoct', 'vacopt', 'vatrct', 'vatrpt'], false, '…ni en PDF');
  perform pg_temp.como('xchel+marca-mos@arqosuv.com');
  perform pg_temp.igual((catastro_ficha('140100000000031')->'campos') ?| array['cacoct', 'vacopt', 'vatrct', 'vatrpt'], false, 'admin_marca tampoco');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  perform pg_temp.igual((select count(*) from jsonb_object_keys(catastro_pdf('140100000000031')->'campos') k where k in ('cacoct', 'vacopt', 'vatrct', 'vatrpt')),
    4::bigint, 'Equipo: los cuatro, también en PDF');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) from jsonb_object_keys(catastro_ficha('140100000000031')->'campos') k where k in ('cacoct', 'vacopt', 'vatrct', 'vatrpt')),
    4::bigint, 'Finanzas: los cuatro');

  perform pg_temp.sistema();
  update catastro_campos_visibles set en_pantalla = (campo = any (catastro_campos_basicos())), en_pdf = (campo = any (catastro_campos_basicos()))
   where organizacion_id = xg and rol in ('comisionista', 'admin_marca');
  perform pg_temp.igual((select count(*) from catastro_campos_visibles where organizacion_id = xg and rol = 'comisionista'
                          and campo in ('cacoct', 'vacopt', 'vatrct', 'vatrpt') and (en_pantalla or en_pdf)), 0::bigint,
    'Por omisión, apagados para el comisionista');
  delete from catastro_predios where clave = '140100000000031';
  delete from catastro_mosaicos;
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  delete from membresias where persona_id in (eq, mar);
  update herramientas set activa = false, roles = array['admin_org', 'finanzas', 'admin_marca', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Aviso de privacidad: actualizado y limpieza de IP
-- 0064: quien ya era usuario no ve "Actualizamos…" hasta que se publique otra versión; al publicarla, sí, hasta que
-- toque "Entendido" (se guarda versión y fecha). Quien la aceptó con los términos no la vuelve a ver. El resumen de IP
-- se borra a los 30 días. El aviso simplificado sale sin sesión.
do $$
declare
  xg  uuid := pg_temp.xg();
  ana uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  v   integer;
  v_slug text;
begin
  perform pg_temp.sistema();
  -- Una versión publicada y todos al día (como quedan los usuarios de hoy con la migración).
  update ajustes set aviso_privacidad = 'Aviso integral de prueba. Última actualización: [FECHA DE PUBLICACIÓN].' where organizacion_id = xg;
  v := (select aviso_version from ajustes where organizacion_id = xg);
  insert into avisos_vistos (organizacion_id, persona_id, aviso_version, origen)
  select xg, m.persona_id, v, 'inicial' from membresias m where m.organizacion_id = xg and m.activa on conflict do nothing;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(aviso_por_ver(), null::jsonb, 'Con la versión vigente vista, no hay aviso');

  -- Se publica una versión nueva: todos la ven hasta "Entendido".
  perform pg_temp.sistema();
  update ajustes set aviso_privacidad = 'Aviso integral de prueba, versión nueva. Última actualización: [FECHA DE PUBLICACIÓN].' where organizacion_id = xg;
  perform pg_temp.igual((select aviso_version from ajustes where organizacion_id = xg), v + 1, 'Publicar el texto nuevo sube la versión');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((aviso_por_ver()->>'version')::integer, v + 1, 'Ana ve "Actualizamos nuestro aviso"');
  perform pg_temp.debe_fallar(format($q$select marcar_aviso_visto(%s)$q$, v), 'no es la versión vigente', 'Solo se marca la versión vigente');
  perform marcar_aviso_visto(v + 1);
  perform marcar_aviso_visto(v + 1);
  perform pg_temp.igual(aviso_por_ver(), null::jsonb, '"Entendido" lo quita');
  perform pg_temp.igual((select count(*) from avisos_vistos where persona_id = ana and aviso_version = v + 1 and origen = 'entendido' and visto_en is not null),
    1::bigint, 'Se guarda versión y fecha, una vez');
  perform pg_temp.debe_fallar($q$insert into avisos_vistos (persona_id, aviso_version) values (mi_persona_id(), 99)$q$, 'permission denied',
    'Nadie escribe directo en avisos_vistos');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((aviso_por_ver()->>'version')::integer, v + 1, 'Finanzas también lo ve, aparte de Ana');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar($q$select aviso_por_ver()$q$, 'permission denied', 'Sin sesión, no');

  -- Aviso simplificado, sin sesión.
  perform pg_temp.sistema();
  update ajustes set aviso_simplificado = 'Aviso simplificado de prueba.' where organizacion_id = xg;
  v_slug := (select o.slug from organizaciones o where o.id = xg);
  perform pg_temp.como(null);
  perform pg_temp.igual(aviso_privacidad_publico(v_slug)->>'simplificado', 'Aviso simplificado de prueba.',
    'El aviso simplificado sale sin sesión');

  -- Resumen de IP: a los 30 días se borra; el de hace 29, no.
  perform pg_temp.sistema();
  insert into solicitudes_alta (organizacion_id, nombre, correo, telefono, rfc, aviso_version, aviso_aceptado_en, ip_resumen, creada_en)
  values (xg, 'Alta vieja IP', 'ipvieja@tasa.test', '4421112233', 'XAXX010101000', v, now(), 'ipvieja', now() - interval '31 days'),
         (xg, 'Alta reciente IP', 'ipnueva@tasa.test', '4421112234', 'XAXX010101000', v, now(), 'ipnueva', now() - interval '29 days');
  perform limpiar_datos_tecnicos();
  perform pg_temp.igual((select string_agg(coalesce(ip_resumen, '—'), ',' order by creada_en) from solicitudes_alta where correo like 'ip%@tasa.test'),
    '—,ipnueva', 'El resumen de IP de más de 30 días se borra; el reciente se queda');
  perform pg_temp.igual(has_function_privilege('authenticated', 'limpiar_datos_tecnicos()', 'execute'), false, 'La limpieza solo la corre el cron');
  delete from solicitudes_alta where correo like 'ip%@tasa.test';
end;
$$;

-- @@ DXF del mapa catastral
-- 0065: nadie lo tiene por omisión (403); admin_org siempre y sin límite; admin_org autoriza con saldo o sin límite,
-- agrega y quita, con bitácora y motivo. Cada predio nuevo resta 1; el mismo predio otra vez no; con saldo 0, 429 y
-- "Pedir más" (alerta dentro de Tasa). Solo predios guardados; nada de propietario en lo que regresa.
do $$
declare
  xg  uuid := pg_temp.xg();
  ana uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  eq  uuid := (select id from personas where correo = 'xchel+equipo-mos@arqosuv.com');
  d   jsonb;
  geo jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.59295],[-100.3923,20.5928]]]}';
begin
  perform pg_temp.sistema();
  insert into membresias (persona_id, organizacion_id, rol) values (eq, xg, 'equipo');
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  insert into catastro_predios (clave, municipio, geometria, consultado_en) values
    ('140100000000071', '14', geo, now()), ('140100000000072', '14', geo, now()), ('140100000000073', '14', geo, now());
  insert into catastro_propietarios (organizacion_id, clave, propietarios) values (xg, '140100000000071', '[{"nombre":"Propietaria DXF","porcentaje":100}]');

  -- Nadie por omisión.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(mi_dxf()->>'autorizado', 'false', 'Sin autorización, el comisionista no tiene DXF');
  perform pg_temp.igual(catastro_dxf('140100000000071')->>'estado', '403', 'No autorizado: rechazado (403)');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000071')->>'estado', '403', 'Equipo tampoco por omisión');
  -- admin_org: siempre, sin límite, y queda en el registro.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(mi_dxf()->>'sin_limite', 'true', 'admin_org: sin límite');
  d := catastro_dxf('140100000000071');
  perform pg_temp.igual(d->'geometria', geo, 'Regresa el polígono guardado');
  perform pg_temp.igual(d::text like '%Propietaria%' or d ? 'campos' or d ? 'privados', false, 'Nada de propietario ni de la ficha en el DXF');
  perform pg_temp.igual(catastro_dxf('140100000000099')->>'estado', '404', 'Solo predios guardados (no consulta la fuente)');

  -- Solo admin_org autoriza.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format($q$select dxf_autorizar(%L, 3, 'prueba')$q$, ana), 'Solo admin_org', 'Finanzas no autoriza');
  perform pg_temp.debe_fallar($q$insert into dxf_autorizaciones (organizacion_id, persona_id, saldo) values (pg_temp.xg(), mi_persona_id(), 99)$q$,
    'permission denied', 'Nadie escribe directo el saldo');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select dxf_autorizar(%L, 3, 'x')$q$, ana), 'motivo', 'Sin motivo no se autoriza');
  perform dxf_autorizar(ana, 1, 'Cliente con planos');

  -- Saldo 1: el primer predio resta; el mismo otra vez no; otro predio, ya no (429) y botón para pedir más.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(mi_dxf()->>'saldo', '1', 'Autorizada con saldo 1');
  perform pg_temp.debe_fallar($q$select pedir_mas_dxf()$q$, 'Todavía', 'Con saldo no pide más');
  perform pg_temp.igual((catastro_dxf('140100000000071')->>'saldo')::integer, 0, 'La descarga resta 1');
  perform pg_temp.igual((catastro_dxf('140100000000071')->>'saldo')::integer, 0, 'El mismo predio otra vez no resta');
  perform pg_temp.igual(catastro_dxf('140100000000072')->>'estado', '429', 'Con saldo 0, otro predio: rechazado (429)');
  perform pg_temp.igual((select veces || '/' || saldo_despues from dxf_descargas where persona_id = ana and clave = '140100000000071'), '2/0',
    'Registro de uso: veces y saldo restante');
  perform pg_temp.igual((select count(*) from dxf_descargas where persona_id = ana), 1::bigint, 'El rechazado no deja registro');
  perform pedir_mas_dxf();
  perform pedir_mas_dxf();
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where organizacion_id = xg and tipo = 'cupo_agotado' and resuelta_en is null
                           and codigo = ana || ':mapa_catastral_dxf:saldo'), 1::bigint, '"Pedir más": una alerta para admin_org');

  -- Agregar suma al saldo y cierra la alerta; sin límite; quitar.
  perform pg_temp.como('xchel@arqosuv.com');
  perform dxf_agregar(ana, 2, 'Pidió más');
  perform pg_temp.igual((select saldo from dxf_autorizaciones where persona_id = ana), 2, 'Agregar suma al saldo');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'cupo_agotado' and resuelta_en is null and codigo like '%dxf%'), 0::bigint,
    'Dar saldo cierra el pedido');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((catastro_dxf('140100000000072')->>'saldo')::integer, 1, 'Con saldo nuevo baja otro predio');
  perform pg_temp.como('xchel@arqosuv.com');
  perform dxf_autorizar(eq, null, 'Equipo de campo');
  perform pg_temp.debe_fallar(format($q$select dxf_agregar(%L, 5, 'más')$q$, eq), 'sin límite', 'A quien no tiene límite no se le suma');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000073')->>'saldo', null, 'Equipo sin límite');
  perform pg_temp.como('xchel@arqosuv.com');
  perform dxf_quitar(ana, 'Ya no lo necesita');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000071')->>'estado', '403', 'Sin autorización ya no baja, ni lo ya bajado');
  perform pg_temp.igual((select count(*) from dxf_movimientos), 0::bigint, 'El comisionista no ve la bitácora');
  perform pg_temp.igual((select count(*) from dxf_descargas), 2::bigint, 'Ve solo su historial');

  -- Bitácora: quién, cuánto y motivo.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select string_agg(accion || ':' || coalesce(cantidad::text, '-') || ':' || motivo, ', ' order by id)
                           from dxf_movimientos where persona_id = ana and hecho_por = (select id from personas where correo = 'xchel@arqosuv.com')),
    'autorizar:1:Cliente con planos, agregar:2:Pidió más, quitar:-:Ya no lo necesita', 'Bitácora con quién, cuánto y motivo (finanzas la lee)');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar($q$select count(*) from dxf_descargas$q$, 'permission denied', 'Sin sesión, nada');

  perform pg_temp.sistema();
  delete from catastro_propietarios where clave = '140100000000071';
  delete from catastro_predios where clave like '1401000000000%';
  delete from membresias where persona_id = eq;
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Geometría UTM y kardex
-- 0066: se guarda la geometría UTM de la fuente (misma lista blanca); volver a consultar solo por más precisión
-- no deja versión en el kardex, un dato distinto o un polígono que de verdad se movió sí; 'mantenimiento' no
-- cuenta en el uso; la ficha y el DXF la llevan.
create function pg_temp.cgu(p_persona uuid, p_clave text, p_geo jsonb, p_utm jsonb, p_datos jsonb, p_modo text) returns void language plpgsql as $f$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform catastro_guardar(pg_temp.xg(), p_persona, p_clave, p_geo, null, null, null, p_datos, 'completo', null, p_modo, p_utm);
  perform pg_temp.sistema();
end;
$f$;

do $$
declare
  xg   uuid := pg_temp.xg();
  yo   uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  geo6 jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.5928]]]}';
  -- Lo mismo con 9 decimales: difiere menos que el redondeo anterior.
  geo9 jsonb := '{"type":"Polygon","coordinates":[[[-100.392300412,20.592799603],[-100.392099588,20.592800397],[-100.392100401,20.592950499],[-100.392300412,20.592799603]]]}';
  -- Un vértice que de verdad se movió (~1 m).
  geom jsonb := '{"type":"Polygon","coordinates":[[[-100.39231,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.39231,20.5928]]]}';
  utm  jsonb := '{"type":"Polygon","coordinates":[[[352000.137,2280000.482],[352020.137,2280000.482],[352020.137,2280030.482],[352000.137,2280000.482]]]}';
  v_usos bigint;
begin
  perform pg_temp.sistema();
  update herramientas set activa = true where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  delete from usos_herramienta where herramienta like 'mapa_catastral%';

  perform pg_temp.cgu(yo, '140100000000081', geo6, null, '{"colonia":"A"}', 'consulta');
  v_usos := (select count(*) from usos_herramienta where herramienta = 'mapa_catastral');
  perform pg_temp.cgu(yo, '140100000000081', geo9, utm, '{"colonia":"A"}', 'mantenimiento');
  perform pg_temp.igual((select count(*) from catastro_versiones where clave = '140100000000081'), 0::bigint,
    'Re-consultar solo por precisión no deja versión en el kardex');
  perform pg_temp.igual((select geometria_utm from catastro_predios where clave = '140100000000081'), utm, 'Se guarda la geometría UTM tal cual');
  perform pg_temp.igual((select geometria from catastro_predios where clave = '140100000000081'), geo9, 'Y la de grados con 9 decimales');
  perform pg_temp.igual((select count(*) from usos_herramienta where herramienta = 'mapa_catastral'), v_usos, 'Mantenimiento no cuenta en el uso');

  perform pg_temp.cgu(yo, '140100000000081', geo9, utm, '{"colonia":"B"}', 'mantenimiento');
  perform pg_temp.igual((select cambios from catastro_versiones where clave = '140100000000081'), '{colonia}'::text[],
    'Otro dato que cambió sí se registra (y solo ese)');
  perform pg_temp.cgu(yo, '140100000000081', geom, null, '{"colonia":"B"}', 'actualizar');
  perform pg_temp.igual((select cambios from catastro_versiones where clave = '140100000000081' order by id desc limit 1), '{geometria}'::text[],
    'Un polígono que de verdad se movió sí es cambio');
  perform pg_temp.igual((select (antes->'geometria') = geo9 from catastro_versiones where clave = '140100000000081' order by id desc limit 1), true,
    'El kardex guarda el polígono anterior');
  perform pg_temp.igual((select geometria_utm from catastro_predios where clave = '140100000000081'), null::jsonb,
    'Polígono nuevo sin UTM: no se queda la UTM del anterior');

  perform pg_temp.debe_fallar(format($q$select pg_temp.cgu(%L, '140100000000082', %L, '{"type":"Polygon","coordinates":[],"propietario":"x"}', '{}', 'consulta')$q$, yo, geo6),
    'geometria_utm', 'La geometría UTM pasa por la lista blanca');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select catastro_guardar(pg_temp.xg(), mi_persona_id(), '140100000000083', %L, null, null, null, '{}', 'completo', null, 'mantenimiento', null)$q$, geo6),
    'permission denied', 'Solo el servidor guarda (ni admin_org con su sesión)');

  perform pg_temp.sistema();
  update catastro_predios set geometria = geo9, geometria_utm = utm where clave = '140100000000081';
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_ficha('140100000000081')->'geometria_utm', utm, 'La ficha lleva la geometría UTM');
  perform pg_temp.igual(catastro_dxf('140100000000081')->'geometria_utm', utm, 'El DXF también');

  perform pg_temp.sistema();
  delete from dxf_descargas where clave = '140100000000081';
  delete from catastro_predios where clave like '1401000000000%';
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Kardex: ajuste de lector
-- 0067: si una re-consulta solo agrega campos o cambia "---" (por vacío o por un valor), la versión es
-- 'ajuste_lector' (sin cambio en la fuente); si un valor real cambia o se pierde, es 'cambio' como siempre.
do $$
declare
  xg  uuid := pg_temp.xg();
  yo  uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  geo jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.5928]]]}';
  ult text;
begin
  perform pg_temp.sistema();
  update herramientas set activa = true where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');

  perform pg_temp.cgu(yo, '140100000000091', geo, null,
    '{"colonia":"A","manzana":"---","ubicacion":"CALLE UNO 10 int. --- ---, COLONIA A, CP ---, QUERETARO"}', 'consulta');
  -- Campo nuevo (calle), "---" que se llena (manzana) y la dirección sin sus "---": ajuste de lector.
  perform pg_temp.cgu(yo, '140100000000091', geo, null,
    '{"colonia":"A","manzana":"031","calle":"UNO","ubicacion":"CALLE UNO 10, COLONIA A, QUERETARO"}', 'mantenimiento');
  select tipo || ':' || array_to_string(cambios, ',') into ult from catastro_versiones where clave = '140100000000091' order by id desc limit 1;
  perform pg_temp.igual(ult, 'ajuste_lector:calle,manzana,ubicacion', 'Solo campos nuevos y "---" llenados: ajuste de lector');

  -- "---" que queda vacío: también ajuste.
  perform pg_temp.cgu(yo, '140100000000091', geo, null,
    '{"colonia":"A","manzana":"031","calle":"UNO","ubicacion":"CALLE UNO 10, COLONIA A, QUERETARO","num_int":"---"}', 'mantenimiento');
  perform pg_temp.cgu(yo, '140100000000091', geo, null,
    '{"colonia":"A","manzana":"031","calle":"UNO","ubicacion":"CALLE UNO 10, COLONIA A, QUERETARO"}', 'mantenimiento');
  perform pg_temp.igual((select tipo from catastro_versiones where clave = '140100000000091' order by id desc limit 1), 'ajuste_lector',
    '"---" que queda vacío: ajuste de lector');

  -- Un valor real que cambia: cambio.
  perform pg_temp.cgu(yo, '140100000000091', geo, null,
    '{"colonia":"B","manzana":"031","calle":"UNO","ubicacion":"CALLE UNO 10, COLONIA A, QUERETARO"}', 'actualizar');
  perform pg_temp.igual((select tipo from catastro_versiones where clave = '140100000000091' order by id desc limit 1), 'cambio',
    'Un valor real distinto es cambio');
  -- Un valor real que se pierde: cambio, aunque venga junto con campos nuevos.
  perform pg_temp.cgu(yo, '140100000000091', geo, null,
    '{"colonia":"B","calle":"UNO","ubicacion":"CALLE UNO 10, COLONIA A, QUERETARO","localidad":"QRO"}', 'actualizar');
  perform pg_temp.igual((select tipo || ':' || array_to_string(cambios, ',') from catastro_versiones where clave = '140100000000091' order by id desc limit 1),
    'cambio:localidad,manzana', 'Un valor real que se pierde es cambio');
  -- Un apóstrofo suelto es vacío: llenarlo o quitarlo es ajuste; cambiar un valor real por él, no.
  perform pg_temp.igual(catastro_ajuste_lector('{"clasificacion":"''"}', '{"clasificacion":"CASA"}', '{clasificacion}')
    and catastro_ajuste_lector('{"clasificacion":"''"}', '{}', '{clasificacion}'), true, 'Apóstrofo suelto: vacío, como "---"');
  perform pg_temp.igual(catastro_ajuste_lector('{"clasificacion":"CASA"}', '{"clasificacion":"''"}', '{clasificacion}'), false,
    'Un valor real que se vuelve apóstrofo es cambio');
  -- La dirección con otro número no es ajuste.
  perform pg_temp.igual(catastro_ajuste_lector('{"ubicacion":"CALLE UNO 10 int. --- ---"}', '{"ubicacion":"CALLE UNO 12"}', '{ubicacion}'), false,
    'Dirección distinta además de los "---": cambio');

  -- La ficha lleva el tipo.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select string_agg(h->>'tipo', ',' order by h->>'reemplazada_en') from jsonb_array_elements(catastro_ficha('140100000000091')->'historial') h),
    'ajuste_lector,ajuste_lector,ajuste_lector,cambio,cambio', 'La ficha lleva el tipo de cada versión');

  perform pg_temp.sistema();
  delete from catastro_predios where clave like '1401000000000%';
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Superficie del Registro Público solo para el equipo
-- 0068: aunque la configuración la abra para el comisionista, la base no le manda rppc_area_terreno; al equipo sí.
do $$
declare
  xg  uuid := pg_temp.xg();
  geo jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.5928]]]}';
begin
  perform pg_temp.sistema();
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  insert into catastro_predios (clave, municipio, geometria, sup_terreno, extra)
  values ('140100000000095', '14', geo, 159.04, '{"rppc_area_terreno":160}');
  update catastro_campos_visibles set en_pantalla = true, en_pdf = true
   where organizacion_id = xg and campo = 'rppc_area_terreno' and rol in ('comisionista', 'finanzas');

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((catastro_ficha('140100000000095')->'campos') ? 'rppc_area_terreno', false,
    'El comisionista no recibe la superficie del Registro Público aunque se abra por error');
  perform pg_temp.igual((catastro_ficha('140100000000095')->'campos'->>'sup_terreno')::numeric, 159.04, 'La de catastro sí');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((catastro_ficha('140100000000095')->'campos'->>'rppc_area_terreno')::numeric, 160::numeric, 'El equipo sí la recibe');

  perform pg_temp.sistema();
  update catastro_campos_visibles set en_pantalla = (campo = any (catastro_campos_basicos())), en_pdf = (campo = any (catastro_campos_basicos()))
   where organizacion_id = xg and campo = 'rppc_area_terreno' and rol = 'comisionista';
  delete from catastro_predios where clave = '140100000000095';
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Suspender de verdad
-- 0069: suspendida, con su token vigente, la persona no lee ni escribe NADA (tampoco lo suyo) y sus sesiones de
-- Supabase Auth se cierran. Reactivar lo revierte. Solo admin_org, con motivo en la bitácora.
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  uana uuid := (select user_id from personas where correo = 'xchel+ana@arqosuv.com');
  n    bigint;
  v    integer := (select aviso_version from ajustes where organizacion_id = pg_temp.xg());
begin
  perform pg_temp.sistema();
  insert into auth.sessions (user_id, user_agent) values (uana, 'Celular'), (uana, 'Computadora');
  delete from avisos_vistos where persona_id = ana;

  -- Antes: Ana ve lo suyo y puede escribir lo suyo.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from personas where id = ana), 1::bigint, 'Activa: lee su propia persona');
  perform pg_temp.igual((select count(*) from comisionistas where persona_id = ana) > 0, true, 'Activa: lee su ficha de comisionista');
  -- Lo suyo se escribe por funciones (no hay escritura directa en tablas): marcar el aviso visto.
  perform marcar_aviso_visto(v);
  perform pg_temp.igual((select count(*) from avisos_vistos where persona_id = ana), 1::bigint, 'Activa: puede escribir lo suyo');

  -- Solo admin_org suspende, con motivo.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format($q$select suspender_persona(%L, 'prueba')$q$, ana), 'Solo admin_org', 'Finanzas no suspende');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select suspender_persona(%L, 'x')$q$, ana), 'motivo', 'Sin motivo no se suspende');
  perform pg_temp.debe_fallar($q$select suspender_persona(mi_persona_id(), 'prueba')$q$, 'contigo', 'Nadie se suspende a sí mismo');
  perform suspender_persona(ana, 'Uso indebido del mapa');

  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from auth.sessions where user_id = uana), 0::bigint, 'Suspender cierra sus sesiones');
  perform pg_temp.igual((select motivo from bitacora where tabla = 'membresias' and despues->>'persona_id' = ana::text order by id desc limit 1),
    'Suspendida: Uso indebido del mapa', 'Queda en la bitácora con motivo');

  -- Con su token vigente: nada.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(mi_persona_id(), null::uuid, 'Suspendida: la base no la reconoce');
  perform pg_temp.igual(mi_sesion(), null::jsonb, 'Suspendida: no hay sesión');
  perform pg_temp.igual((select count(*) from personas), 0::bigint, 'Suspendida: no lee ni su propia persona');
  perform pg_temp.igual((select count(*) from comisionistas), 0::bigint, 'Suspendida: no lee su ficha');
  perform pg_temp.igual((select count(*) from solicitudes), 0::bigint, 'Suspendida: no lee sus solicitudes');
  perform pg_temp.igual((select count(*) from usos_herramienta) + (select count(*) from dxf_descargas) + (select count(*) from avisos_vistos),
    0::bigint, 'Suspendida: no lee su uso, sus DXF ni sus avisos');
  perform pg_temp.debe_fallar(format($q$select marcar_aviso_visto(%s)$q$, v), 'Sin sesión', 'Suspendida: no puede escribir lo suyo');
  perform pg_temp.debe_fallar($q$update personas set telefono = telefono$q$, 'permission denied', 'Suspendida: ni directo en tablas');
  perform pg_temp.debe_fallar($q$select pedir_mas_dxf()$q$, 'no está disponible', 'Suspendida: las funciones tampoco la dejan');

  -- Reactivar lo revierte (sus sesiones no vuelven: entra de nuevo con su código).
  perform pg_temp.como('xchel@arqosuv.com');
  perform reactivar_persona(ana, 'Aclarado');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(mi_persona_id(), ana, 'Reactivada: la base la reconoce');
  perform pg_temp.igual((select count(*) from personas where id = ana), 1::bigint, 'Reactivada: lee lo suyo');

  -- Cerrar sesiones sin suspender; y desactivar por otro camino también las cierra.
  perform pg_temp.sistema();
  insert into auth.sessions (user_id, user_agent) values (uana, 'Celular');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(cerrar_sesiones_persona(ana, 'Perdió el celular'), 1, 'Cerrar sesiones: cuántas');
  perform pg_temp.igual(mi_persona_id() is not null, true, 'Quien cierra no se afecta');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'auth.sessions' and registro_id = ana::text and motivo = 'Cerrar sesiones: Perdió el celular'),
    1::bigint, 'Cerrar sesiones queda en la bitácora');
  insert into auth.sessions (user_id, user_agent) values (uana, 'Celular');
  perform pg_temp.como('xchel@arqosuv.com');
  perform cambiar_activo_comisionista(ana, false);
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from auth.sessions where user_id = uana), 0::bigint, 'Desactivar desde su ficha también cierra sesiones');
  perform pg_temp.como('xchel@arqosuv.com');
  perform cambiar_activo_comisionista(ana, true);
  perform pg_temp.sistema();
end;
$$;

-- @@ Eventos de uso y origen de la solicitud
-- 0070: cada consulta (fuente o guardado), PDF, DXF, cálculo, acceso y cada denegación queda en eventos_uso; la
-- denegación la registra la misma función que niega. Nadie escribe directo; cada quien lee lo suyo y el staff, todo.
-- La solicitud de "Cotizar avalúo" queda marcada como del mapa y ligada a su consulta; la de la calculadora, también.
create function pg_temp.consulta_servidor(p_persona uuid, p_clave text, p_origen text, p_resultado text, p_ms integer) returns bigint
language plpgsql as $f$
declare
  v bigint;
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := catastro_registrar_consulta(pg_temp.xg(), p_persona, p_clave, p_origen, p_resultado, p_ms);
  perform pg_temp.sistema();
  return v;
end;
$f$;

do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  nv   uuid;
  geo  jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.5928]]]}';
  ev   bigint;
  s    uuid;
  r    jsonb;
begin
  perform pg_temp.sistema();
  delete from eventos_uso;
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  insert into catastro_predios (clave, municipio, geometria) values ('140100000000101', '14', geo), ('140100000000102', '14', geo);
  nv := nivel_del_mes(xg, ana, mes_mx(now()));
  update cupos_herramienta set cantidad = 0 where organizacion_id = xg and herramienta = 'mapa_catastral' and nivel_id = nv;
  update cupos_herramienta set cantidad = 1 where organizacion_id = xg and herramienta = 'mapa_catastral_pdf' and nivel_id = nv;
  delete from usos_herramienta where herramienta like 'mapa_catastral%';

  -- Mapa: sin cupo, la base niega Y registra (403/429 con su motivo).
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_pedir_consulta('140100000000101') like '%límite%', true, 'Sin cupo no va a la fuente');
  perform pg_temp.sistema();
  perform pg_temp.igual((select codigo || ':' || estado_http || ':' || clave from eventos_uso where persona_id = ana and evento = 'denegado'),
    'sin_cupo:429:140100000000101', 'La denegación queda registrada con motivo, estado y clave');

  -- Lo que resuelve el servidor: fuente (con duración) y guardado (reuso). Solo el servidor lo registra.
  perform pg_temp.consulta_servidor(ana, '140100000000101', 'fuente', 'ok', 1234);
  perform pg_temp.consulta_servidor(ana, '140100000000101', 'guardado', 'ok', null);
  perform pg_temp.igual((select string_agg(origen || ':' || resultado || ':' || coalesce(duracion_ms::text, '-') || ':' || consumio, ',' order by id)
                           from eventos_uso where persona_id = ana and evento = 'consulta'),
    'fuente:ok:1234:true,guardado:ok:-:false', 'Consulta de la fuente con duración y reuso de lo guardado');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select catastro_registrar_consulta(pg_temp.xg(), %L, '140100000000101', 'fuente', 'ok', 1)$q$, ana),
    'permission denied', 'Nadie con sesión inventa consultas');
  perform pg_temp.debe_fallar($q$insert into eventos_uso (organizacion_id, herramienta, evento, resultado) values (pg_temp.xg(), 'acceso', 'acceso', 'ok')$q$,
    'permission denied', 'Nadie escribe directo en eventos_uso');

  -- PDF: el primero gasta cupo, el mismo otra vez no; sin cupo, 429 registrado.
  r := catastro_pdf('140100000000101');
  perform catastro_pdf('140100000000101');
  perform pg_temp.igual(catastro_pdf('140100000000102')->>'estado', '429', 'PDF sin cupo: 429');
  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(evento || ':' || consumio || ':' || coalesce(codigo, '-'), ',' order by id) from eventos_uso
                           where persona_id = ana and herramienta = 'mapa_catastral_pdf'),
    'pdf:true:-,pdf:false:-,denegado:false:sin_cupo', 'PDF: gasta la primera vez, no la segunda; la denegación queda');

  -- DXF: no autorizada, 403 registrado.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000101')->>'estado', '403', 'DXF sin autorización: 403');
  -- Calculadora: sin el modo, nulo y registrado.
  perform pg_temp.igual(guardar_calculo_traslado('completa', null, 'Querétaro', 'V', '{}', '{}'), null::uuid, 'Calculadora completa sin el modo');
  -- Mosaicos: el comisionista no; se registra una vez por hora, no cada mosaico.
  perform catastro_permiso_mosaico();
  perform catastro_permiso_mosaico();
  -- Acceso: fecha y navegador, sin IP.
  perform registrar_acceso('Chrome en Android');
  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(herramienta || ':' || codigo || ':' || estado_http, ',' order by id) from eventos_uso
                           where persona_id = ana and evento = 'denegado' and herramienta <> 'mapa_catastral' and herramienta <> 'mapa_catastral_pdf'),
    'mapa_catastral_dxf:no_autorizado:403,calculadora_traslado_completa:sin_herramienta:403,mapa_catastral_mosaicos:rol:403',
    'DXF, calculadora y mosaicos registran su denegación (mosaicos, una vez)');
  perform pg_temp.igual((select referencia from eventos_uso where persona_id = ana and evento = 'acceso'), 'Chrome en Android', 'El acceso queda con su navegador');

  -- Quién lee qué.
  perform registrar_evento(xg, (select id from personas where correo = 'gaby@tasa.test'), 'acceso', 'acceso', null, null, 'ok');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from eventos_uso where persona_id is distinct from ana), 0::bigint, 'El comisionista solo ve lo suyo');
  perform pg_temp.igual((select count(*) from eventos_uso) > 0, true, 'Y sí ve lo suyo (Mi uso)');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual((select count(*) from eventos_uso where persona_id = ana) > 0, true, 'Finanzas ve el uso de la organización');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar($q$select count(*) from eventos_uso$q$, 'permission denied', 'Sin sesión, nada');

  -- Origen de la solicitud: "Cotizar avalúo" desde el mapa queda ligada a la última consulta de esa clave.
  perform pg_temp.sistema();
  ev := pg_temp.consulta_servidor(ana, '140100000000102', 'fuente', 'ok', 900);
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, inmueble_clave_catastral, cliente_nombre, creado_por)
  values (ana, 'cotizacion', 'portal', (select id from servicios where organizacion_id = xg and activo order by orden limit 1),
          'Calle del Mapa 1', '140100000000102', 'Cliente del mapa', ana)
  returning id into s;
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select ligar_solicitud_al_mapa(%L, '140100000000102')$q$, s), 'no es tuya', 'Nadie liga una solicitud ajena');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform ligar_solicitud_al_mapa(s, '140100000000102');
  perform pg_temp.sistema();
  perform pg_temp.igual((select origen_herramienta || ':' || (evento_origen_id = ev) from solicitudes where id = s), 'mapa_catastral:true',
    'La solicitud vino del mapa, ligada a su consulta');
  perform pg_temp.igual((select count(*) from solicitudes where calculo_traslado_id is not null and origen_herramienta is distinct from 'calculadora_traslado'),
    0::bigint, 'Las de la calculadora quedan marcadas como de la calculadora');

  delete from solicitudes where id = s;
  delete from catastro_predios where clave like '1401000000001%';
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  update cupos_herramienta set cantidad = null where organizacion_id = xg and herramienta like 'mapa_catastral%' and nivel_id = nv;
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Accesos y conservación
-- 0071: la pantalla de Accesos solo para admin_org; la IP sale recortada; el historial trae eventos y bitácora con
-- motivo. eventos_uso y las fallas de la fuente se borran a los 12 meses; lo reciente se queda.
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  uana uuid := (select user_id from personas where correo = 'xchel+ana@arqosuv.com');
  a    jsonb;
begin
  perform pg_temp.sistema();
  delete from eventos_uso;
  insert into auth.sessions (user_id, user_agent, ip) values (uana, 'Mozilla/5.0 (Linux; Android 14) Chrome/130.0 Mobile', '189.203.45.67');
  perform registrar_evento(xg, ana, 'acceso', 'acceso', null, null, 'ok', null, null, false, null, 'Chrome en Android');
  perform registrar_evento(xg, ana, 'mapa_catastral', 'denegado', null, '140100000000101', 'denegado', 'sin_cupo', 429::smallint);

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format($q$select accesos_persona(%L)$q$, ana), 'Solo admin_org', 'Finanzas no ve Accesos');
  perform pg_temp.debe_fallar($q$select * from accesos_lista()$q$, 'Solo admin_org', 'Ni la lista');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select accesos_persona(%L)$q$, ana), 'Solo admin_org', 'El comisionista tampoco, ni la suya');

  perform pg_temp.como('xchel@arqosuv.com');
  perform suspender_persona(ana, 'Revisión de uso');
  perform reactivar_persona(ana, 'Todo en orden');
  perform pg_temp.sistema();
  insert into auth.sessions (user_id, user_agent, ip) values (uana, 'Mozilla/5.0 (Linux; Android 14) Chrome/130.0 Mobile', '189.203.45.67');
  perform pg_temp.como('xchel@arqosuv.com');
  a := accesos_persona(ana);
  perform pg_temp.igual(a->>'rol', 'comisionista', 'Accesos: rol');
  perform pg_temp.igual(a->'sesiones'->0->>'ip', '189.203.x.x', 'La IP sale recortada');
  perform pg_temp.igual(a::text like '%45.67%', false, 'La IP completa nunca sale de la base');
  perform pg_temp.igual(a->>'ultimo_acceso' is not null, true, 'Último acceso');
  perform pg_temp.igual((select count(*) from jsonb_array_elements(a->'eventos') e where e->>'codigo' = 'sin_cupo'), 1::bigint, 'Historial: la denegación');
  perform pg_temp.igual((select string_agg(b->>'motivo', ' / ' order by b->>'creado_en') from jsonb_array_elements(a->'bitacora') b
                          where b->>'tabla' = 'membresias' and b->>'motivo' is not null) like '%Suspendida: Revisión de uso / Reactivada: Todo en orden',
    true, 'Historial: suspensión y reactivación con motivo, en orden');
  perform pg_temp.igual(a->'cupos' ? 'mapa_catastral', true, 'Cupos del mes');
  perform pg_temp.igual((select count(*) from accesos_lista() where persona_id = ana and sesiones = 1), 1::bigint, 'Lista con sus sesiones abiertas');

  -- Conservación: 12 meses.
  perform pg_temp.sistema();
  insert into eventos_uso (organizacion_id, persona_id, herramienta, evento, resultado, creado_en)
  values (xg, ana, 'acceso', 'acceso', 'ok', now() - interval '13 months'), (xg, ana, 'acceso', 'acceso', 'ok', now() - interval '11 months');
  insert into catastro_fallas (organizacion_id, persona_id, servicio, ocurrida_en)
  values (xg, ana, 'mapa', now() - interval '13 months'), (xg, ana, 'mapa', now() - interval '11 months');
  perform limpiar_datos_tecnicos();
  perform pg_temp.igual((select count(*) from eventos_uso where creado_en < now() - interval '12 months'), 0::bigint, 'Eventos de más de 12 meses: borrados');
  perform pg_temp.igual((select count(*) from eventos_uso where creado_en between now() - interval '12 months' and now() - interval '10 months'), 1::bigint,
    'Los de 11 meses se quedan');
  perform pg_temp.igual((select count(*) from catastro_fallas where ocurrida_en < now() - interval '12 months'), 0::bigint, 'Fallas de más de 12 meses: borradas');
  perform pg_temp.igual((select count(*) from catastro_fallas where ocurrida_en < now() - interval '10 months'), 1::bigint, 'Las de 11 meses se quedan');

  delete from eventos_uso;
  delete from catastro_fallas;
  delete from auth.sessions where user_id = uana;
end;
$$;

-- @@ Humo marcado
-- 0072: solo con la clave exacta (su huella coincide) un evento queda como humo; una clave falsa o ninguna, no.
-- Lo de humo no cuenta en el cupo ni sale en el historial de Accesos.
do $$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  nv   uuid;
  geo  jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.5928]]]}';
begin
  perform pg_temp.sistema();
  -- En la prueba, la huella de una clave conocida (la real vive en .env.local de quien corre humo).
  update humo_huella set huella = encode(sha256(convert_to('clave-de-prueba', 'UTF8')), 'hex');
  delete from eventos_uso;
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  insert into catastro_predios (clave, municipio, geometria) values ('140100000000111', '14', geo), ('140100000000112', '14', geo);
  nv := nivel_del_mes(xg, ana, mes_mx(now()));
  update cupos_herramienta set cantidad = 1 where organizacion_id = xg and herramienta = 'mapa_catastral_pdf' and nivel_id = nv;
  delete from usos_herramienta where herramienta like 'mapa_catastral%';

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform set_config('request.headers', '{"x-tasa-humo":"otra-clave"}', true);
  perform pg_temp.igual(es_humo(), false, 'Con una clave falsa no es humo');
  perform set_config('request.headers', '', true);
  perform pg_temp.igual(es_humo(), false, 'Sin encabezado no es humo');
  perform registrar_acceso('Chrome en Android');

  -- Humo con su clave: el PDF no gasta cupo y el evento queda marcado.
  perform set_config('request.headers', '{"x-tasa-humo":"clave-de-prueba"}', true);
  perform pg_temp.igual(es_humo(), true, 'Con la clave exacta sí es humo');
  perform catastro_pdf('140100000000111');
  perform registrar_acceso('Servidor');
  perform pg_temp.igual((select usados from mi_cupo('mapa_catastral_pdf')), 0, 'El PDF de humo no cuenta en el cupo');
  perform set_config('request.headers', '', true);
  perform pg_temp.igual(catastro_pdf('140100000000112')->>'error', null, 'Por eso Ana todavía tiene su PDF del mes');
  perform pg_temp.igual((select usados from mi_cupo('mapa_catastral_pdf')), 1, 'El PDF normal sí cuenta');

  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(evento || ':' || coalesce(referencia, clave, '-') || ':' || humo, ',' order by id) from eventos_uso where persona_id = ana),
    'acceso:Chrome en Android:false,pdf:140100000000111:true,acceso:Servidor:true,pdf:140100000000112:false',
    'Cada evento queda marcado como humo o no, según la clave');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from jsonb_array_elements(accesos_persona(ana)->'eventos') e where (e->>'humo')::boolean), 0::bigint,
    'El historial de Accesos no trae lo de humo');
  perform pg_temp.igual((select string_agg(e->>'referencia', ',') from jsonb_array_elements(accesos_persona(ana)->'eventos') e where e->>'evento' = 'acceso'),
    'Chrome en Android', 'Solo el acceso normal');

  perform pg_temp.sistema();
  delete from eventos_uso;
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  delete from catastro_predios where clave like '1401000000001%';
  update cupos_herramienta set cantidad = null where organizacion_id = xg and herramienta like 'mapa_catastral%' and nivel_id = nv;
  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$$;

-- @@ Estadísticas y bitácora de la organización
-- 0073: los números salen de eventos_uso, usos, alertas y solicitudes, sin humo; admin_org y finanzas leen, el
-- comisionista no. La bitácora: solo admin_org y solo lo de su organización.
do $$
declare
  xg  uuid := pg_temp.xg();
  ana uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  hoy date := (now() at time zone 'America/Mexico_City')::date;
  geo jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.5928]]]}';
  st  jsonb;
  pa  jsonb;
  em  jsonb;
  bi  jsonb;
begin
  perform pg_temp.sistema();
  delete from eventos_uso;
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  insert into catastro_predios (clave, municipio, geometria, colonia) values ('140100000000121', '14', geo, 'Centro'), ('140100000000122', '14', geo, 'Centro');
  -- 2 de la fuente (1 y 3 s), 1 falla, 3 de lo guardado; un PDF, un DXF, un cálculo rápido, una denegación; y una de humo.
  perform registrar_evento(xg, ana, 'mapa_catastral', 'consulta', 'fuente', '140100000000121', 'ok', null, null, true, 1000);
  perform registrar_evento(xg, ana, 'mapa_catastral', 'consulta', 'fuente', '140100000000122', 'ok', null, null, true, 3000);
  perform registrar_evento(xg, ana, 'mapa_catastral', 'consulta', 'fuente', null, 'falla', null, null, false, 12000);
  perform registrar_evento(xg, ana, 'mapa_catastral', 'consulta', 'guardado', '140100000000121', 'ok');
  perform registrar_evento(xg, ana, 'mapa_catastral', 'consulta', 'guardado', '140100000000121', 'ok');
  perform registrar_evento(xg, ana, 'mapa_catastral', 'consulta', 'guardado', '140100000000122', 'ok');
  perform registrar_evento(xg, ana, 'mapa_catastral_pdf', 'pdf', 'guardado', '140100000000121', 'ok', null, null, true);
  perform registrar_evento(xg, ana, 'mapa_catastral_dxf', 'dxf', 'guardado', '140100000000121', 'ok', null, null, true);
  perform registrar_evento(xg, ana, 'calculadora_traslado', 'calculo', null, null, 'ok', null, null, true);
  perform registrar_evento(xg, ana, 'mapa_catastral_pdf', 'denegado', null, '140100000000122', 'denegado', 'sin_cupo', 429::smallint);
  insert into eventos_uso (organizacion_id, persona_id, herramienta, evento, origen, clave, resultado, humo)
  values (xg, ana, 'mapa_catastral', 'consulta', 'fuente', '140100000000121', 'ok', true);
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo) values (xg, ana, 'mapa_catastral', 'consulta'), (xg, ana, 'mapa_catastral', 'consulta');
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, humo) values (xg, ana, 'mapa_catastral', 'consulta', true);
  insert into alertas (organizacion_id, tipo, codigo, mensaje) values (xg, 'cupo_agotado', ana || ':mapa_catastral_pdf:2026-11', 'pide más');
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, inmueble_clave_catastral, cliente_nombre, creado_por,
                           origen_herramienta, estado, estatus_publico, monto_honorarios, aceptada_en)
  values (ana, 'cotizacion', 'portal', (select id from servicios where organizacion_id = xg and activo order by orden limit 1),
          'Calle Estadística 1', '140100000000121', 'Cliente estadística', ana, 'mapa_catastral', 'tramite', 'aceptada', 1000, now());

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$select estadisticas(%L, %L)$q$, hoy, hoy), 'Solo administración', 'El comisionista no ve estadísticas');
  perform pg_temp.como('gaby@tasa.test');
  st := estadisticas(hoy, hoy);
  perform pg_temp.igual(st->'uso'->>'fuente' || '/' || (st->'uso'->>'guardado') || '/' || (st->'uso'->>'fallas'), '2/3/1',
    'Uso: 2 de la fuente, 3 de lo guardado, 1 falla (sin la de humo)');
  perform pg_temp.igual((st->'uso'->>'pdf') || '/' || (st->'uso'->>'dxf') || '/' || (st->'uso'->>'calculo_rapida') || '/' || (st->'uso'->>'denegaciones'),
    '1/1/1/1', 'PDF, DXF, cálculo y denegaciones');
  pa := (select p from jsonb_array_elements(st->'personas') p where p->>'persona_id' = ana::text);
  perform pg_temp.igual((pa->'cupos'->'mapa_catastral'->>'usados')::int, 2, 'Por persona: 2 consultas (la de humo no cuenta)');
  perform pg_temp.igual((pa->>'pidio_mas')::int || '/' || (pa->>'denegaciones'),
    (select count(*) from alertas where tipo = 'cupo_agotado' and codigo like ana::text || ':%' and creada_en >= hoy::timestamp at time zone 'America/Mexico_City') || '/1',
    'Por persona: cuántas veces pidió más en el periodo y su denegación');
  em := (select e from jsonb_array_elements(st->'embudo') e where e->>'persona_id' = ana::text);
  perform pg_temp.igual(em->>'mapa_consultas' || '→' || (em->>'mapa_solicitudes') || '→' || (em->>'mapa_tramites'), '6→1→1',
    'Embudo del mapa: consultas → solicitudes → trámites');
  perform pg_temp.igual((select z->>'colonia' || ':' || (z->>'consultas') || ':' || (z->>'predios') from jsonb_array_elements(st->'zonas') z
                          where z->>'colonia' = 'Centro'), 'Centro:5:2', 'Por colonia: consultas y predios');
  perform pg_temp.igual((select d->>'consultas' || '/' || (d->>'fallas') || '/' || (d->>'ms_promedio') from jsonb_array_elements(st->'salud') d),
    '3/1/2000', 'Salud de la fuente: consultas, fallas y tiempo promedio (sin contar la falla)');
  st := estadisticas(hoy, hoy, null, null, 'mapa_catastral_pdf');
  perform pg_temp.igual((st->'uso'->>'fuente') || '/' || (st->'uso'->>'pdf'), '0/1', 'Filtro por herramienta');
  perform pg_temp.debe_fallar(format($q$select estadisticas(%L, %L)$q$, hoy, hoy - 1), 'Periodo inválido', 'Periodo al revés');

  -- Bitácora: admin_org, solo su organización.
  perform pg_temp.debe_fallar(format($q$select bitacora_org(%L, %L)$q$, hoy, hoy), 'Solo admin_org', 'Finanzas no lee la bitácora');
  perform pg_temp.como('xchel@arqosuv.com');
  perform suspender_persona(ana, 'Prueba de bitácora');
  perform reactivar_persona(ana, 'Fin de prueba');
  bi := bitacora_org(hoy, hoy, ana);
  perform pg_temp.igual((select count(*) from jsonb_array_elements(bi->'filas') f where f->>'motivo' like 'Suspendida: Prueba de bitácora%'), 1::bigint,
    'La bitácora trae la suspensión con su motivo');
  perform pg_temp.igual((select count(*) from jsonb_array_elements(bitacora_org(hoy, hoy)->'filas') f
                          where f->>'tabla' = 'membresias' and f::text like '%' || pg_temp.notion_xg()::text || '%'), 0::bigint,
    'Nada de otra organización');

  perform pg_temp.sistema();
  delete from solicitudes where cliente_nombre = 'Cliente estadística';
  delete from alertas where mensaje = 'pide más';
  delete from eventos_uso;
  delete from usos_herramienta where herramienta like 'mapa_catastral%';
  delete from catastro_predios where clave like '1401000000001%';
end;
$$;

-- @@ Inactividad de comisionistas
-- 0075: 6 meses sin trabajo cobrado → aviso, y 15 días después, inactiva (se apagan Mapa y Calculadora completa; la
-- rápida sigue). Un trabajo cobrado la reactiva al instante; un paquete vigente la mantiene activa; admin_org reactiva a mano.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  ines  uuid;
  s     uuid;
  r     jsonb;
  original text;
begin
  perform pg_temp.sistema();
  ines := pg_temp.comisionista('Ines Inactiva');
  insert into auth.users (email) values ('ines.inactiva@ref.test');
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista'], niveles = null
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf', 'calculadora_traslado', 'calculadora_traslado_completa');

  -- Recién dada de alta: activa.
  perform pg_temp.igual(inactividad_de(xg, ines)->>'estado', 'activa', 'Recién dada de alta está activa');
  perform revisar_inactividad();
  perform pg_temp.igual(inactividad_de(xg, ines)->>'estado', 'activa', 'El cron no le avisa nada');

  -- 7 meses sin trabajo: primero el aviso, no la inactivación (15 días de aviso siempre).
  update membresias set creado_en = now() - interval '7 months' where persona_id = ines;
  r := revisar_inactividad();
  perform pg_temp.igual(inactividad_de(xg, ines)->>'estado', 'por_vencer', 'Con 7 meses sin trabajo, primero se le avisa');
  perform pg_temp.igual((inactividad_de(xg, ines)->>'dias')::integer, 15, 'Le quedan 15 días');
  perform revisar_inactividad();
  perform pg_temp.igual(esta_inactiva(xg, ines), false, 'Durante el aviso sigue activa');

  -- Pasados los 15 días del aviso: inactiva.
  update membresias set inactividad_avisada_en = now() - interval '16 days' where persona_id = ines;
  perform revisar_inactividad();
  perform pg_temp.igual(inactividad_de(xg, ines)->>'estado', 'inactiva', '6 meses sin trabajo y 15 días de aviso: inactiva');
  perform pg_temp.igual((select motivo from bitacora where tabla = 'membresias' and registro_id = (select id::text from membresias where persona_id = ines)
                          order by id desc limit 1), 'Inactiva: 6 meses sin trabajo cobrado', 'Queda en la bitácora con su motivo');

  perform pg_temp.como('ines.inactiva@ref.test');
  perform pg_temp.igual((select string_agg(clave, ',' order by clave) from mis_herramientas()
                          where clave in ('mapa_catastral', 'mapa_catastral_pdf', 'calculadora_traslado', 'calculadora_traslado_completa')),
    'calculadora_traslado', 'Inactiva: se apagan Mapa, su PDF y la Calculadora completa; la rápida sigue');
  perform pg_temp.igual((select count(*) from mis_herramientas() where clave in ('mi_tarjeta', 'para_tus_clientes')) =
                        (select count(*) from herramientas where organizacion_id = xg and activa and clave in ('mi_tarjeta', 'para_tus_clientes')
                           and 'comisionista' = any (roles) and niveles is null), true, 'Conserva su tarjeta y la liga para clientes');
  perform pg_temp.igual(mi_inactividad()->>'estado', 'inactiva', 'Ella ve su propio estado');
  perform pg_temp.debe_fallar('select * from inactividad_org()', 'Solo administración', 'El comisionista no ve la lista');
  perform pg_temp.sistema();
  perform pg_temp.igual(catastro_tiene_herramienta(xg, ines), false, 'La base le niega el mapa (consulta, PDF y DXF)');

  -- Un trabajo cobrado la reactiva al instante, sin esperar al cron.
  s := pg_temp.pagado(ines, 2000, mes_de(hoy_mx()));
  perform set_config('session_replication_role', 'replica', true);
  update solicitudes set pagado_en = (now() at time zone 'America/Mexico_City')::date where id = s;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.igual(inactividad_de(xg, ines)->>'estado', 'activa', 'Con un trabajo cobrado vuelve a activa al instante');
  perform pg_temp.igual(catastro_tiene_herramienta(xg, ines), true, 'Y recupera el mapa');
  r := revisar_inactividad();
  perform pg_temp.igual((r->>'reactivadas')::integer >= 1, true, 'El cron deja el registro de la reactivación');
  perform pg_temp.igual((select inactiva_desde from membresias where persona_id = ines), null::timestamptz, 'Sin marca de inactiva');

  -- Inactiva otra vez (todo su historial viejo) y admin_org la reactiva a mano con motivo.
  perform set_config('session_replication_role', 'replica', true);
  update solicitudes set pagado_en = pagado_en - 300 where id = s;
  perform set_config('session_replication_role', 'origin', true);
  update membresias set inactividad_avisada_en = now() - interval '20 days', inactiva_desde = now() - interval '1 day' where persona_id = ines;
  perform pg_temp.igual(esta_inactiva(xg, ines), true, 'Vuelve a estar inactiva');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select estado from inactividad_org() where persona_id = ines), 'inactiva', 'Accesos y Estadísticas la ven inactiva');
  perform pg_temp.debe_fallar(format('select reactivar_inactiva(%L, %L)', ines, ''), 'motivo', 'Sin motivo no se reactiva');
  perform reactivar_inactiva(ines, 'Volvió a mandar trabajo');
  perform pg_temp.igual((select estado from inactividad_org() where persona_id = ines), 'activa', 'admin_org la reactiva a mano');
  perform pg_temp.debe_fallar(format('select reactivar_inactiva(%L, %L)', ines, 'otra vez'), 'no está inactiva', 'Activa no se reactiva');
  perform pg_temp.sistema();

  -- Un paquete vigente cuenta como actividad: nunca queda inactiva (el monedero redefine paquete_vigente_de).
  update membresias set actividad_manual_en = null, creado_en = now() - interval '2 years', inactividad_avisada_en = now() - interval '20 days'
   where persona_id = ines;
  original := pg_get_functiondef('paquete_vigente_de(uuid, uuid)'::regprocedure);
  execute format($f$create or replace function paquete_vigente_de(p_org uuid, p_persona uuid) returns boolean language sql stable
                    security definer set search_path = public as $b$ select p_persona = %L::uuid $b$ $f$, ines);
  perform revisar_inactividad();
  perform pg_temp.igual(inactividad_de(xg, ines)->>'estado', 'activa', 'Con paquete vigente nunca queda inactiva');
  perform pg_temp.igual((select inactividad_avisada_en from membresias where persona_id = ines), null::timestamptz, 'Y el paquete quita el aviso');
  execute original;

  update herramientas set activa = false where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  update membresias set activa = false where persona_id = ines;
end;
$sec$;

-- @@ Límite de equipos conectados
-- 0076: al entrar con el máximo de equipos, se cierra la sesión de último uso más antiguo (evento en eventos_uso);
-- admin_org sin límite; humo no cuenta; el cron cierra sesiones sin uso en 30 días; admin_org edita los máximos.
do $sec$
declare
  ana_u  uuid := (select user_id from personas where correo = 'xchel+ana@arqosuv.com');
  ana    uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  adm_u  uuid := (select user_id from personas where correo = 'xchel@arqosuv.com');
  nueva  uuid := gen_random_uuid();
  humo_s uuid := gen_random_uuid();
  otra   uuid := gen_random_uuid();
  vieja  uuid := gen_random_uuid();
  r      jsonb;
begin
  perform pg_temp.sistema();
  delete from auth.sessions where user_id in (ana_u, adm_u);
  delete from eventos_uso where evento = 'cierre_limite';
  insert into auth.sessions (user_id, created_at, updated_at, user_agent) values
    (ana_u, now() - interval '10 days', now() - interval '1 day',  'Mozilla/5.0 (Windows NT 10.0) Chrome/130.0 Safari/537.36'),
    (ana_u, now() - interval '20 days', now() - interval '2 days', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Version/18.0 Mobile Safari/604.1'),
    (ana_u, now() - interval '1 day',   now() - interval '3 hours', 'Mozilla/5.0 (Linux; Android 14) Chrome/130.0 Mobile Safari/537.36');
  insert into auth.sessions (id, user_id, user_agent) values (nueva, ana_u, 'Mozilla/5.0 (Macintosh; Mac OS X 14_0) Firefox/131.0');

  -- Cuarto inicio de sesión de un comisionista (máximo 3): se cierra la de último uso más antiguo.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform set_config('request.jwt.claims', json_build_object('sub', ana_u, 'session_id', nueva)::text, true);
  perform set_config('request.headers', '', true);
  r := al_entrar('Firefox en Mac');
  perform pg_temp.igual(r, '{"cerradas": ["Safari en iPhone"], "maximo": 3}'::jsonb, 'El cuarto equipo cierra la sesión de uso más viejo');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from auth.sessions where user_id = ana_u), 3::bigint, 'Quedan 3 sesiones');
  perform pg_temp.igual(exists (select 1 from auth.sessions where id = nueva), true, 'La sesión nueva no se toca');
  perform pg_temp.igual((select string_agg(evento || ':' || codigo || ':' || referencia, ',') from eventos_uso where persona_id = ana and evento = 'cierre_limite'),
    'cierre_limite:limite_equipos:Safari en iPhone', 'Queda el evento con el navegador cerrado');

  -- Humo no cuenta: entra sin cerrar nada, y su sesión no se cierra por el límite.
  insert into auth.sessions (id, user_id, user_agent) values (humo_s, ana_u, 'node');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform set_config('request.jwt.claims', json_build_object('sub', ana_u, 'session_id', humo_s)::text, true);
  perform set_config('request.headers', '{"x-tasa-humo":"clave-de-prueba"}', true);
  r := al_entrar('Servidor');
  perform set_config('request.headers', '', true);
  perform pg_temp.igual(r->'cerradas', '[]'::jsonb, 'Humo entra sin cerrar sesiones');
  perform pg_temp.sistema();
  perform pg_temp.igual(equipos_abiertos(ana), 3, 'La sesión de humo no cuenta');
  insert into auth.sessions (id, user_id, user_agent) values (otra, ana_u, 'Mozilla/5.0 (Linux; Android 14) SamsungBrowser/25.0 Chrome/121.0 Mobile Safari/537.36');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform set_config('request.jwt.claims', json_build_object('sub', ana_u, 'session_id', otra)::text, true);
  r := al_entrar('Samsung Internet en Android');
  perform pg_temp.igual(r->'cerradas', '["Chrome en Windows"]'::jsonb, 'El siguiente equipo cierra una normal, no la de humo');
  perform pg_temp.sistema();
  perform pg_temp.igual(exists (select 1 from auth.sessions where id = humo_s), true, 'La sesión de humo sigue');

  -- admin_org sin límite.
  insert into auth.sessions (user_id, updated_at) select adm_u, now() - make_interval(hours => g) from generate_series(1, 6) g;
  insert into auth.sessions (id, user_id) values (vieja, adm_u);
  perform pg_temp.como('xchel@arqosuv.com');
  perform set_config('request.jwt.claims', json_build_object('sub', adm_u, 'session_id', vieja)::text, true);
  perform pg_temp.igual(al_entrar('Chrome en Mac')->'cerradas', '[]'::jsonb, 'admin_org no tiene límite');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from auth.sessions where user_id = adm_u), 7::bigint, 'Con 7 equipos');

  -- Accesos: equipos, máximo y cierres por límite del mes.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select equipos || ' de ' || maximo || ' · ' || cierres_mes from equipos_org() where persona_id = ana), '3 de 3 · 2',
    'Accesos ve 3 de 3 y 2 cierres por límite en el mes');
  perform pg_temp.igual((select maximo from equipos_org() where persona_id = (select id from personas where user_id = adm_u)), null::integer,
    'admin_org, sin máximo');

  -- admin_org edita los máximos (con bitácora); el comisionista no.
  perform pg_temp.debe_fallar($q$select guardar_limite_equipos('{"comisionista": 0}')$q$, 'de 1 a 20', 'Cero equipos no');
  perform guardar_limite_equipos('{"comisionista": 2, "equipo": 3, "finanzas": 3, "admin_marca": null}');
  perform pg_temp.igual((select limite_equipos from ajustes where organizacion_id = pg_temp.xg()),
    '{"comisionista": 2, "equipo": 3, "finanzas": 3}'::jsonb, 'Se guardan los máximos (vacío = sin límite)');
  perform pg_temp.igual((select motivo from bitacora where tabla = 'ajustes' order by id desc limit 1), 'Límite de equipos', 'Queda en la bitácora');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select guardar_limite_equipos('{"comisionista": 9}')$q$, 'Solo admin_org', 'El comisionista no cambia su máximo');
  perform pg_temp.debe_fallar('select * from equipos_org()', 'Solo admin_org', 'Ni ve los equipos de los demás');

  -- El cron: sesión de 31 días sin uso se cierra (cualquier rol); la de 29, no.
  perform pg_temp.sistema();
  insert into auth.sessions (user_id, created_at, updated_at) values (adm_u, now() - interval '40 days', now() - interval '31 days'),
                                                                    (adm_u, now() - interval '40 days', now() - interval '29 days');
  perform pg_temp.igual(cerrar_sesiones_sin_uso() >= 1, true, 'El cron cierra lo que lleva 31 días sin uso');
  perform pg_temp.igual((select count(*) from auth.sessions where updated_at < now() - interval '30 days'), 0::bigint, 'No queda ninguna de más de 30 días');
  perform pg_temp.igual((select count(*) from auth.sessions where user_id = adm_u and updated_at < now() - interval '28 days'), 1::bigint, 'La de 29 días sigue');

  update ajustes set limite_equipos = '{"comisionista": 3, "equipo": 3, "finanzas": 3, "admin_marca": 3}' where organizacion_id = pg_temp.xg();
  delete from auth.sessions where user_id in (ana_u, adm_u);
end;
$sec$;

-- @@ Monedero de paquetes de crédito
-- 0077: compra y confirmación; aplicación total y parcial (sin comisión ni bono en la parte con crédito); cancelación
-- devuelve; subida; renovación suma saldo; vencimiento; convertir comisión; beneficios solo mientras está vigente.
do $sec$
declare
  xg     uuid := pg_temp.xg();
  ana    uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  b0     solicitudes%rowtype;
  c1     uuid;
  c2     uuid;
  lote   uuid;
  sa     uuid;
  sb     uuid;
  sc     uuid;
  v_dxf  integer;
  v_ter  integer;
  v_cie  uuid;
  pend   uuid;
  rr     uuid;
  qq     uuid;
  sr     uuid;
  m      date := mes_de(hoy_mx());
begin
  perform pg_temp.sistema();
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;
  perform pg_temp.igual((select count(*) from paquetes where organizacion_id = xg and activo), 4::bigint, 'La organización nace con los 4 paquetes');
  update ajustes set cuenta_paquetes = b0.cuenta_receptora_id where organizacion_id = xg;
  delete from dxf_autorizaciones where persona_id = ana;
  v_ter := (select max(version) from terminos_paquetes where organizacion_id = xg);

  -- Compra: el comisionista elige y acepta los términos; nace por pagar.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(jsonb_array_length(mis_paquetes()->'catalogo'), 4, 'Ana ve el catálogo');
  perform pg_temp.igual((mis_paquetes()->'terminos'->>'texto') like '%al monto de honorarios de la cotización aceptada%', true, 'Términos con el texto nuevo');
  perform pg_temp.debe_fallar(format('select pedir_paquete(%L, %L, 99)', (select id from paquetes where organizacion_id = xg and clave = 'trimestral'), 'compra'),
    'términos vigentes', 'Sin aceptar los términos vigentes no compra');
  c1 := pedir_paquete((select id from paquetes where organizacion_id = xg and clave = 'trimestral'), 'compra', v_ter);
  perform pg_temp.igual((select estado || ' ' || precio || ' ' || credito || ' v' || terminos_version from compras_paquete where id = c1),
    'por_pagar 10000.00 12000.00 v1', 'La compra nace por pagar, con versión de términos');
  perform pg_temp.debe_fallar(format('select pedir_paquete(%L, %L, %s)', (select id from paquetes where organizacion_id = xg and clave = 'mensual'), 'compra', v_ter),
    'compra por pagar', 'Una compra por pagar a la vez');
  perform pg_temp.debe_fallar(format('select confirmar_compra_paquete(%L, 10000, %L, %L, %L, null)', c1, hoy_mx(), b0.cuenta_receptora_id, 'REF1'),
    'Solo finanzas', 'El comisionista no se confirma su pago');
  perform pg_temp.igual(mis_paquetes()->>'saldo', '0', 'Sin confirmar, sin saldo');

  -- Finanzas confirma: crédito cargado, beneficios activos, DXF extra.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select confirmar_compra_paquete(%L, 9000, %L, %L, %L, null)', c1, hoy_mx(), b0.cuenta_receptora_id, 'REF1'),
    'no es el precio', 'El monto tiene que ser el precio');
  perform confirmar_compra_paquete(c1, 10000, hoy_mx(), b0.cuenta_receptora_id, 'REF1', 'A-123');
  perform pg_temp.sistema();
  perform pg_temp.igual(saldo_credito(xg, ana), 12000.00::numeric, 'Confirmado: 12,000 de crédito');
  perform pg_temp.igual((select vence from compras_paquete where id = c1), (hoy_mx() + interval '3 months')::date - 1, 'Vigencia de 3 meses');
  perform pg_temp.igual((select saldo from dxf_autorizaciones where persona_id = ana), 5, '+5 DXF al saldo');
  perform pg_temp.igual(paquete_vigente_de(xg, ana), true, 'Con paquete vigente cuenta como actividad');
  perform pg_temp.igual((select limite from cupo_de(xg, ana, 'calculadora_traslado_completa')), null::integer, 'Herramientas sin límite');
  perform pg_temp.igual((select motivo from bitacora where tabla = 'compras_paquete' and registro_id = c1::text order by id desc limit 1),
    'Pago de paquete confirmado', 'La confirmación queda en la bitácora');

  -- Aplicación total al solicitar ("Pagar con mi crédito"): honorarios + IVA, sin comisión.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, pagar_con_credito)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Crédito 1', 'Cliente Crédito', b0.marca_id, b0.cuenta_receptora_id,
          true, 5000, 'tramite', 'entregado', now(), true) returning id into sa;
  perform pg_temp.igual((select pagado_en is not null from solicitudes where id = sa), true, 'Pagado completo con crédito');
  perform pg_temp.igual((select credito_honorarios from solicitudes where id = sa), 5000.00::numeric, 'Los honorarios van con crédito');
  perform pg_temp.igual(saldo_credito(xg, ana), 6200.00::numeric, 'Consume honorarios + IVA (5,800)');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = sa), 0::bigint, 'Sin comisión en lo pagado con crédito');
  perform pg_temp.igual((select via || ' ' || estado from pagos where solicitud_id = sa), 'credito confirmado', 'Queda como pago con crédito');
  perform pg_temp.igual((select entrega_prioritaria from solicitudes where id = sa), false, 'El trimestral no da entrega prioritaria');

  -- Aplicación parcial (finanzas, sin factura): la diferencia se paga normal y esa parte sí genera comisión.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Crédito 2', 'Cliente Parcial', b0.marca_id, b0.cuenta_receptora_id,
          false, 8000, 'tramite', 'entregado', now()) returning id into sb;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select aplicar_credito(%L, 3000)', sb), 'Solo finanzas', 'El comisionista no aplica crédito desde el detalle');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(aplicar_credito(sb, 3000), 3000.00::numeric, 'Finanzas aplica 3,000');
  perform pg_temp.sistema();
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por) values (sb, 'directo', 5000, hoy_mx(), 'REF-B', ana);
  update pagos set estado = 'confirmado' where solicitud_id = sb and via = 'directo';
  perform pg_temp.igual((select base || ' ' || tipo from comisiones where solicitud_id = sb), '5000.00 comision', 'Comisión solo sobre los 5,000 en dinero');
  perform pg_temp.igual(saldo_credito(xg, ana), 3200.00::numeric, 'Saldo 3,200');

  -- Bono por referido: también solo sobre la parte en dinero.
  rr := pg_temp.comisionista('Rosa Credito');
  perform pg_temp.pagado(rr, 5000, m);
  qq := pg_temp.comisionista('Quique Credito', rr);
  sr := pg_temp.pagado(qq, 10000, m);
  perform set_config('session_replication_role', 'replica', true);
  update solicitudes set credito_honorarios = 4000 where id = sr;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.igual((select base || ' ' || porcentaje from bonos_referido_calculados(xg, m) where solicitud = sr), '6000.00 2.00',
    'El bono por referido no cuenta la parte con crédito');
  perform set_config('session_replication_role', 'replica', true);
  update solicitudes set credito_honorarios = 10000 where id = sr;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, m) where solicitud = sr), 0::bigint, 'Todo con crédito: sin bono');

  -- Cancelación: el crédito regresa a su lote, con su vigencia original.
  perform pg_temp.como('xchel@arqosuv.com');
  perform cancelar_trabajo(sa, 'Prueba de devolución');
  perform pg_temp.sistema();
  perform pg_temp.igual(saldo_credito(xg, ana), 9000.00::numeric, 'Cancelar devuelve los 5,800');
  perform pg_temp.igual((select count(*) from movimientos_credito where solicitud_id = sa and tipo = 'devolucion'), 1::bigint, 'Una sola devolución');

  -- Subir de paquete en los primeros 30 días: paga la diferencia, recibe la diferencia de crédito; vigencia desde la compra original.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  c2 := pedir_paquete((select id from paquetes where organizacion_id = xg and clave = 'semestral'), 'subida', v_ter);
  perform pg_temp.igual((select precio || ' ' || credito from compras_paquete where id = c2), '15000.00 19250.00', 'Diferencia de precio y de crédito');
  perform pg_temp.como('gaby@tasa.test');
  perform confirmar_compra_paquete(c2, 15000, hoy_mx(), b0.cuenta_receptora_id, 'REF2', null);
  perform pg_temp.sistema();
  perform pg_temp.igual(saldo_credito(xg, ana), 28250.00::numeric, 'Recibe el crédito del superior (31,250 − 3,000 usados)');
  perform pg_temp.igual((select vence from compras_paquete where id = c1), (hoy_mx() + interval '6 months')::date - 1, 'Vigencia de 6 meses desde la compra original');
  perform pg_temp.igual((paquete_vigente(xg, ana)).clave, 'semestral', 'Ahora es semestral');
  perform pg_temp.igual((select saldo from dxf_autorizaciones where persona_id = ana), 15, 'DXF: +10 de diferencia');
  perform pg_temp.igual(saldo_credito(xg, ana) > 0, true, 'Sigue con saldo');

  -- Con semestral, un trámite nuevo nace con entrega prioritaria.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Crédito 3', 'Cliente Prioritario', b0.marca_id, b0.cuenta_receptora_id,
          false, 1000, 'tramite', 'entregado', now()) returning id into sc;
  perform pg_temp.igual((select entrega_prioritaria from solicitudes where id = sc), true, 'Entrega prioritaria mientras está vigente');

  -- Renovar antes de vencer: el saldo vigente se suma al nuevo paquete.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  c2 := pedir_paquete((select id from paquetes where organizacion_id = xg and clave = 'mensual'), 'renovacion', v_ter);
  perform pg_temp.como('gaby@tasa.test');
  perform confirmar_compra_paquete(c2, 3500, hoy_mx(), b0.cuenta_receptora_id, 'REF3', null);
  perform pg_temp.sistema();
  perform pg_temp.igual(saldo_credito(xg, ana), 32100.00::numeric, 'Renovar suma: 28,250 + 3,850');
  perform pg_temp.igual((select reemplazada_por from compras_paquete where id = c1), c2, 'El lote anterior queda renovado');
  perform pg_temp.igual(saldo_lote(c1), 0::numeric, 'Su saldo pasó al nuevo');
  perform pg_temp.igual((paquete_vigente(xg, ana)).clave, 'mensual', 'Beneficios del paquete nuevo');
  perform pg_temp.igual(herramientas_sin_limite(xg, ana), false, 'El mensual da cupos de nivel Socio, no sin límite');
  perform pg_temp.igual((select n.nombre from niveles n where n.id = nivel_herramientas(xg, ana, mes_mx(now()))) in ('Socio', 'Socio Plus', 'Élite'), true,
    'Con mensual, las herramientas cuentan al menos como Socio');

  -- Vencimiento: el saldo se pierde y queda registrado; se acaban los beneficios.
  update compras_paquete set vence = hoy_mx() - 1 where id = c2;
  perform pg_temp.igual(vencer_creditos(), 1, 'El cron vence el lote');
  perform pg_temp.igual(saldo_lote(c2), 0::numeric, 'Saldo en cero');
  perform pg_temp.igual((select -monto from movimientos_credito where compra_id = c2 and tipo = 'vencimiento'), 32100.00::numeric, 'Queda el movimiento de vencimiento');
  perform pg_temp.igual(paquete_vigente_de(xg, ana), false, 'Sin paquete vigente');
  perform pg_temp.igual(nivel_herramientas(xg, ana, mes_mx(now())), nivel_del_mes(xg, ana, mes_mx(now())), 'Beneficios solo mientras está vigente');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select aplicar_credito(%L, 100)', sc), 'sin saldo', 'Sin saldo vigente no se aplica');

  -- Convertir la comisión del cierre en crédito.
  perform pg_temp.sistema();
  v_cie := (select id from cierres where organizacion_id = xg order by mes desc limit 1);
  -- Lo que ya se le debía queda pagado; su último pendiente queda en 4,000 por cobrar.
  perform set_config('session_replication_role', 'replica', true);
  update pendientes_comision set pagado = monto, pagado_en = hoy_mx() where comisionista_id = ana;
  pend := (select id from pendientes_comision where comisionista_id = ana order by mes desc limit 1);
  if pend is null then
    insert into pendientes_comision (organizacion_id, comisionista_id, cierre_id, mes, monto)
    values (xg, ana, v_cie, (select mes from cierres where id = v_cie), 4000) returning id into pend;
  else
    update pendientes_comision set monto = 4000, pagado = 0, pagado_en = null where id = pend;
  end if;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select comprar_paquete_con_comision(%L, %s)', (select id from paquetes where organizacion_id = xg and clave = 'trimestral'), v_ter),
    'no alcanza', 'Si la comisión no alcanza, no');
  c2 := comprar_paquete_con_comision((select id from paquetes where organizacion_id = xg and clave = 'mensual'), v_ter);
  perform pg_temp.sistema();
  perform pg_temp.igual((select estado || ' ' || forma_pago from compras_paquete where id = c2), 'confirmada comision', 'Comprado con su comisión, al instante');
  perform pg_temp.igual((select pagado from pendientes_comision where id = pend), 3500.00::numeric, 'Se cobra 3,500 de la comisión; el resto se paga normal');
  perform pg_temp.igual((select o.nombre || ' ' || g.externo_pendiente from pagos_comision g join origenes_pago o on o.id = g.origen_id
                          where g.id = (select pago_comision_id from compras_paquete where id = c2)), 'Crédito Tasa false',
    'Pago de comisión con origen Crédito Tasa, sin ir a Notion todavía');
  perform pg_temp.igual(saldo_credito(xg, ana), 3850.00::numeric, 'Crédito del mensual cargado');

  -- Nadie ve el monedero de otro.
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from movimientos_credito where persona_id = ana), 0::bigint, 'Beto no ve movimientos de Ana');
  perform pg_temp.debe_fallar('select paquetes_admin()', 'Solo administración', 'Ni la administración de paquetes');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(jsonb_array_length(paquetes_admin()->'lotes') >= 2, true, 'Finanzas ve los paquetes vendidos');

  perform pg_temp.sistema();
end;
$sec$;

-- @@ Crédito: avisos al no aplicarse y montos para Notion
-- 0078: "Pagar con mi crédito" que no se puede aplicar avisa al comisionista y deja alerta a finanzas; con saldo
-- insuficiente aplica lo que hay y avisa del resto. Cada aplicación guarda su costo (bonificación sin IVA) para Notion.
do $sec$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  b0   solicitudes%rowtype;
  se   uuid;
  sp   uuid;
  sn   uuid;
  c    record;
begin
  perform pg_temp.sistema();
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;
  delete from avisos_comisionista;
  perform pg_temp.igual(saldo_credito(xg, ana), 3850.00::numeric, 'Ana empieza con 3,850 (su mensual)');

  -- Estimado sin monto final: no se aplica, se avisa y queda alerta.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, honorario_tipo, honorario_estimado, estado, estatus_publico, aceptada_en, pagar_con_credito)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Aviso 1', 'Cliente Estimado', b0.marca_id, b0.cuenta_receptora_id,
          false, 4000, 'estimado', 4000, 'tramite', 'entregado', now(), true) returning id into se;
  perform pg_temp.igual((select texto from avisos_comisionista where solicitud_id = se),
    'No se pudo aplicar tu crédito a tu trabajo de Cliente Estimado porque su honorario es estimado y todavía no tiene monto final. Se cobrará normal; si tienes dudas, escríbenos.',
    'Aviso al comisionista con el motivo');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = se and tipo = 'credito_no_aplicado' and resuelta_en is null), 1::bigint,
    'Y un pendiente para finanzas');
  perform pg_temp.igual(saldo_credito(xg, ana), 3850.00::numeric, 'No se tocó su saldo');

  -- Saldo insuficiente: aplica lo que hay y avisa del resto.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, pagar_con_credito, externo_id)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Aviso 2', 'Cliente Parcial Aviso', b0.marca_id, b0.cuenta_receptora_id,
          false, 5000, 'tramite', 'entregado', now(), true, 'aaaabbbbccccddddeeeeffff00001111') returning id into sp;
  perform pg_temp.igual(saldo_credito(xg, ana), 0::numeric, 'Aplica todo su saldo');
  perform pg_temp.igual((select texto from avisos_comisionista where solicitud_id = sp),
    'Se aplicaron $3,850.00 de tu crédito a tu trabajo de Cliente Parcial Aviso; tu saldo no alcanzó para $1,150.00, que se cobrará normal. Si tienes dudas, escríbenos.',
    'Avisa lo que se aplicó y lo que falta');
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = sp and tipo = 'credito_no_aplicado'), 1::bigint, 'Finanzas también lo ve');

  -- Costo de la bonificación (mensual: 3,500 por 3,850): 3,850 sin IVA × (1 − 3,500/3,850) = 350.
  select * into c from credito_del_trabajo(sp);
  perform pg_temp.igual(c.credito || ' ' || c.costo, '3850.00 350.00', 'Crédito Tasa 3,850 y Costo crédito 350');
  if hay_conector_notion(xg) then
    perform pg_temp.igual((select externo_credito_pendiente from solicitudes where id = sp), true, 'Queda pendiente de escribir en Notion');
  end if;

  -- Sin saldo: no se aplica y se avisa.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, pagar_con_credito)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Aviso 3', 'Cliente Sin Saldo', b0.marca_id, b0.cuenta_receptora_id,
          false, 1000, 'tramite', 'entregado', now(), true) returning id into sn;
  perform pg_temp.igual((select texto like '%porque no tienes saldo vigente.%' from avisos_comisionista where solicitud_id = sn), true, 'Sin saldo: se avisa');

  -- Ella ve sus avisos; al abrir el trabajo dejan de salir.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from avisos_comisionista where visto_en is null), 3::bigint, 'Ana ve sus tres avisos');
  perform marcar_avisos_del_trabajo(se);
  perform pg_temp.igual((select count(*) from avisos_comisionista where visto_en is null), 2::bigint, 'Visto al abrir el trabajo');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from avisos_comisionista), 0::bigint, 'Beto no ve los avisos de Ana');

  -- Cancelar devuelve el crédito y también el costo (en Notion quedaría en cero).
  perform pg_temp.como('xchel@arqosuv.com');
  perform cancelar_trabajo(sp, 'Prueba de costo');
  perform pg_temp.sistema();
  select * into c from credito_del_trabajo(sp);
  perform pg_temp.igual(c.credito || ' ' || c.costo, '0.00 0.00', 'Devuelto: crédito y costo en cero');
end;
$sec$;

-- @@ Comisión descontada al cliente o cobrada directamente
-- 0079: A) el cliente paga el total menos la comisión: sin comisión ni bono, el nivel cuenta el neto; B) el
-- comisionista ya tomó su comisión: se devenga normal pero nace pagada y no entra al cierre; bono y nivel normales.
-- Ambas se revierten antes de un cierre aprobado y no se mezclan con el crédito.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  rr    uuid := (select id from personas where correo = 'rosa.credito@ref.test');
  fer   uuid;
  b0    solicitudes%rowtype;
  t1    uuid;
  t2    uuid;
  t3    uuid;
  v     jsonb;
  c1    numeric;
  c2    numeric;
  pct   numeric;
  s     solicitudes%rowtype;
begin
  perform pg_temp.sistema();
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;
  fer := pg_temp.comisionista('Fer Descuento', rr);
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (fer, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Descuento 1', 'Cliente Descuento', b0.marca_id, b0.cuenta_receptora_id,
          false, 8900, 'tramite', 'entregado', now()) returning id into t1;

  -- A) La cuenta antes de confirmar, con la tasa vigente del trámite.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select aplicar_modalidad_comision(%L, %L, null)', t1, 'descontada'), 'Solo finanzas', 'El comisionista no lo hace');
  perform pg_temp.como('gaby@tasa.test');
  v := vista_modalidad_comision(t1);
  pct := (v->>'pct')::numeric;
  c1 := round(8900 * pct / 100, 2);
  perform pg_temp.igual((v->>'comision')::numeric, c1, 'Muestra la comisión con la tasa vigente');
  perform pg_temp.igual((v->>'honorario_neto')::numeric, 8900 - c1, 'Y el honorario neto');
  perform aplicar_modalidad_comision(t1, 'descontada', 'Pagó por depósito el neto');
  select * into s from solicitudes where id = t1;
  perform pg_temp.igual(s.monto_honorarios || ' ' || s.monto_total || ' ' || s.modalidad_comision, (8900 - c1) || ' ' || (8900 - c1) || ' descontada',
    'Honorario y total = total − comisión');
  perform pg_temp.sistema();
  perform pg_temp.igual((select motivo from bitacora where tabla = 'solicitudes' and registro_id = t1::text order by id desc limit 1),
    'Comisión descontada al cliente: Pagó por depósito el neto', 'Queda en la bitácora');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(credito_aplicable(t1)->>'motivo', 'Tiene la comisión descontada o cobrada directamente', 'Con A no se aplica crédito');
  perform pg_temp.debe_fallar(format('select aplicar_modalidad_comision(%L, %L, null)', t1, 'tomada'), 'ya tiene la comisión', 'No se aplica dos veces');

  -- Pagan el neto: queda pagado y Tasa no genera comisión en ningún momento.
  perform pg_temp.sistema();
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por) values (t1, 'directo', 8900 - c1, hoy_mx(), 'DEP-A', fer);
  update pagos set estado = 'confirmado' where solicitud_id = t1;
  select * into s from solicitudes where id = t1;
  perform pg_temp.igual(s.pagado_en is not null, true, 'Con el neto queda pagado');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = t1), 0::bigint, 'Sin comisión');
  perform pg_temp.igual((select count(*) from bonos_referido_calculados(xg, s.mes_cierre) where solicitud = t1), 0::bigint, 'Sin bono por referido');
  perform pg_temp.igual((select sum(monto_honorarios) from solicitudes where comisionista_id = fer and mes_cierre = s.mes_cierre and comision_regla <> 'ninguna'),
    8900 - c1, 'Su volumen suma el neto (cuenta para nivel)');
  perform pg_temp.igual((select count(*) from jsonb_array_elements(resumen_del_mes(xg, s.mes_cierre)) f where f->>'comisionista_id' = fer::text), 0::bigint,
    'No entra al cierre');

  -- Revertir A: vuelve el honorario original y deja de estar pagado (falta la comisión).
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select revertir_modalidad_comision(%L, %L)', t1, ''), 'motivo', 'Revertir pide motivo');
  perform revertir_modalidad_comision(t1, 'Se equivocó de trámite');
  perform pg_temp.sistema();
  select * into s from solicitudes where id = t1;
  perform pg_temp.igual(s.monto_honorarios || ' ' || (s.pagado_en is null) || ' ' || coalesce(s.modalidad_comision, '-'), '8900.00 true -',
    'Revertido: 8,900 y sin pagar');

  -- B) El comisionista ya tomó su comisión: total igual; pago "comision" + neto entregado = pagado.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en)
  values (fer, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Tomada 1', 'Cliente Tomada', b0.marca_id, b0.cuenta_receptora_id,
          false, 10000, 'tramite', 'entregado', now()) returning id into t2;
  perform pg_temp.como('gaby@tasa.test');
  c2 := (vista_modalidad_comision(t2)->>'comision')::numeric;
  perform aplicar_modalidad_comision(t2, 'tomada', null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select via || ' ' || monto || ' ' || estado from pagos where solicitud_id = t2), 'comision ' || c2 || ' confirmado',
    'Entra la comisión retenida como pago conciliado');
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por) values (t2, 'directo', 10000 - c2, hoy_mx(), 'DEP-B', fer);
  update pagos set estado = 'confirmado' where solicitud_id = t2 and via = 'directo';
  select * into s from solicitudes where id = t2;
  perform pg_temp.igual(s.monto_total || ' ' || (s.pagado_en is not null), '10000.00 true', 'Total igual y pagado sin saldo pendiente');
  perform pg_temp.igual((select monto || ' ' || estado || ' ' || cobrada_directo || ' ' || nota from comisiones where solicitud_id = t2 and tipo = 'comision'),
    c2 || ' pagada true Cobrada directamente', 'La comisión nace pagada: cobrada directamente');
  perform pg_temp.igual((select count(*) from jsonb_array_elements(resumen_del_mes(xg, s.mes_cierre)) f where f->>'comisionista_id' = fer::text), 0::bigint,
    'Lo cobrado directamente no entra al cierre');
  perform pg_temp.igual((select base from bonos_referido_calculados(xg, s.mes_cierre) where solicitud = t2), 10000.00::numeric, 'El bono por referido sí, sobre el total');
  perform pg_temp.igual((select sum(monto_honorarios) from solicitudes where id = t2), 10000.00::numeric, 'El volumen suma el total');

  -- Con el mes en un cierre aprobado ya no se revierte.
  perform set_config('session_replication_role', 'replica', true);
  update solicitudes set mes_cierre = (select max(mes) from cierres where organizacion_id = xg and estado = 'aprobado') where id = t2;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select revertir_modalidad_comision(%L, %L)', t2, 'Prueba'), 'cierre aprobado', 'Con cierre aprobado no se revierte');
  perform pg_temp.sistema();
  perform set_config('session_replication_role', 'replica', true);
  update solicitudes set mes_cierre = mes_abierto_desde(xg, pagado_en) where id = t2;
  perform set_config('session_replication_role', 'origin', true);

  -- Revertir B: se retira el pago de la comisión, se borra la comisión y vuelve la regla.
  perform pg_temp.como('gaby@tasa.test');
  perform revertir_modalidad_comision(t2, 'No la había tomado');
  perform pg_temp.sistema();
  select * into s from solicitudes where id = t2;
  perform pg_temp.igual((s.pagado_en is null) || ' ' || s.comision_regla || ' ' || coalesce(s.modalidad_comision, '-'), 'true normal -', 'Revertido B');
  perform pg_temp.igual((select estado from pagos where solicitud_id = t2 and via = 'comision'), 'retirado', 'El pago de la comisión queda retirado');
  perform pg_temp.igual((select count(*) from comisiones where solicitud_id = t2), 0::bigint, 'Y su comisión, borrada');

  -- Con crédito aplicado no se puede A ni B.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, credito_honorarios)
  values (fer, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Crédito Mod', 'Cliente Crédito Mod', b0.marca_id, b0.cuenta_receptora_id,
          false, 5000, 'tramite', 'entregado', now(), 1000) returning id into t3;
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(vista_modalidad_comision(t3)->>'motivo', 'Tiene crédito aplicado', 'Con crédito: ni A ni B');
  perform pg_temp.debe_fallar(format('select aplicar_modalidad_comision(%L, %L, null)', t3, 'descontada'), 'crédito', 'Se bloquea');
  perform pg_temp.sistema();
end;
$sec$;

-- @@ Ver como comisionista (solo lectura)
-- 0080: admin_org o finanzas abren una vista de una hora (bitácora). Con el encabezado, la base responde como el
-- comisionista y la petición es de solo lectura: ninguna escritura pasa, ni de funciones security definer.
create function pg_temp.escribir_en_ver_como(p_ana uuid) returns void language plpgsql as $f$
begin
  perform solo_lectura_si_ver_como();
  update personas set nombre = nombre where id = p_ana;
end;
$f$;
create function pg_temp.rpc_en_ver_como() returns void language plpgsql as $f$
begin
  perform solo_lectura_si_ver_como();
  perform marcar_avisos_del_trabajo((select id from solicitudes limit 1));
  insert into eventos_uso (organizacion_id, persona_id, herramienta, evento, resultado) values (pg_temp.xg(), mi_persona_id(), 'acceso', 'acceso', 'ok');
end;
$f$;

do $sec$
declare
  ana     uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  gaby_u  uuid := (select user_id from personas where correo = 'gaby@tasa.test');
  beto_u  uuid := (select user_id from personas where correo = 'xchel+beto@arqosuv.com');
  xchel_u uuid := (select user_id from personas where correo = 'xchel@arqosuv.com');
  v       uuid;
  n_ana   bigint;
  r       jsonb;
begin
  -- Lo que Ana ve de sí misma.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  n_ana := (select count(*) from solicitudes);
  perform pg_temp.debe_fallar(format('select iniciar_ver_como(%L)', ana), 'Solo administración', 'Un comisionista no abre "ver como"');
  perform pg_temp.debe_fallar(format('select resumen_comisionista(%L)', ana), 'Solo administración', 'Ni ve el resumen');

  -- Finanzas abre la vista (queda en la bitácora).
  perform pg_temp.como('gaby@tasa.test');
  r := resumen_comisionista(ana);
  perform pg_temp.igual(r ? 'nivel' and r ? 'siguiente' and r ? 'actividad' and jsonb_array_length(r->'tramites') <= 5, true,
    'Finanzas ve el resumen del comisionista');
  v := iniciar_ver_como(ana);
  perform pg_temp.sistema();
  perform pg_temp.igual((select motivo from bitacora where tabla = 'vistas_como' and registro_id = v::text order by id desc limit 1),
    'Ver como comisionista (solo lectura)', 'Queda en la bitácora quién lo abrió y cuándo');

  -- Con el encabezado: la base responde como Ana.
  perform pg_temp.como('gaby@tasa.test');
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', ana)::text, true);
  perform pg_temp.igual(mi_persona_id(), ana, 'Con la vista abierta, la base responde como Ana');
  perform pg_temp.igual(mi_rol(), 'comisionista', 'Con su rol');
  perform pg_temp.igual((select count(*) from solicitudes), n_ana, 'Y ve exactamente sus trabajos');
  perform pg_temp.igual((mi_sesion()->>'persona_id')::uuid, ana, 'La sesión de la app es la de Ana');

  -- Solo lectura: ni escrituras directas ni funciones que escriben.
  perform pg_temp.debe_fallar(format('select pg_temp.escribir_en_ver_como(%L)', ana), 'read-only', 'Una escritura directa se niega');
  perform pg_temp.debe_fallar('select pg_temp.rpc_en_ver_como()', 'read-only', 'Una función que escribe también');
  perform set_config('request.headers', '', true);

  -- Sin vista válida, el encabezado no da nada.
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', ana)::text, true);
  perform pg_temp.igual(mi_persona_id(), null::uuid, 'Otro con el encabezado no es nadie');
  perform pg_temp.igual((select count(*) from solicitudes), 0::bigint, 'Y no ve nada');
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', 'basura')::text, true);
  perform pg_temp.igual(mi_persona_id(), null::uuid, 'Un encabezado mal formado tampoco');
  perform pg_temp.como('xchel@arqosuv.com');
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', ana)::text, true);
  perform pg_temp.igual(mi_persona_id(), null::uuid, 'Admin sin su propia vista abierta: nadie');
  perform pg_temp.igual(soy_super_plataforma(), false, 'En ver como nadie es super plataforma');
  perform set_config('request.headers', '', true);
  perform pg_temp.igual(soy_super_plataforma(), true, 'Sin el encabezado, Xchel sigue siendo super plataforma');

  -- Vencida o cerrada, se acaba.
  perform pg_temp.sistema();
  update vistas_como set expira_en = now() - interval '1 minute' where id = v;
  perform pg_temp.como('gaby@tasa.test');
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', ana)::text, true);
  perform pg_temp.igual(mi_persona_id(), null::uuid, 'Vencida la hora, ya no');
  perform set_config('request.headers', '', true);
  v := iniciar_ver_como(ana);
  perform cerrar_ver_como();
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', ana)::text, true);
  perform pg_temp.igual(mi_persona_id(), null::uuid, 'Al salir, ya no');
  perform set_config('request.headers', '', true);
  perform pg_temp.igual(mi_persona_id(), (select id from personas where correo = 'gaby@tasa.test'), 'Y vuelve a ser ella');

  -- Sin encabezado la función previa no cambia nada.
  perform solo_lectura_si_ver_como();
  perform pg_temp.igual(current_setting('transaction_read_only'), 'off', 'Sin el encabezado, la petición escribe normal');
  perform pg_temp.sistema();
end;
$sec$;

-- @@ Avance de nivel (actual, próximo mes y lo que falta)
-- 0081: nunca mezcla el nivel actual con el proyectado. Si el próximo mes bajaría, dice cuánto falta para mantener el
-- actual; si ya lo asegura, cuánto falta para subir. Lo ve el comisionista (lo suyo) y administración.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  nina  uuid;
  sp    uuid := (select id from niveles where organizacion_id = pg_temp.xg() and nombre = 'Socio Plus');
  m     date := mes_de(hoy_mx());
  r     jsonb;
begin
  perform pg_temp.sistema();
  nina := pg_temp.comisionista('Nina Nivel');
  insert into auth.users (email) values ('nina.nivel@ref.test');

  -- Sin trabajos: Enlace este mes y el próximo; para subir a Aliado le falta el umbral × meses.
  perform pg_temp.como('gaby@tasa.test');
  r := avance_nivel(nina);
  perform pg_temp.igual(r->'actual'->>'nombre', 'Enlace', 'Este mes: Enlace');
  perform pg_temp.igual(r->'proyectado'->>'nombre', 'Enlace', 'El próximo mes: Enlace');
  perform pg_temp.igual(r->'objetivo'->>'tipo' || ' ' || (r->'objetivo'->>'nombre'), 'subir Aliado', 'Lo que falta es para subir a Aliado');
  perform pg_temp.igual((r->'objetivo'->>'falta')::numeric, ceil((select umbral_minimo from niveles where organizacion_id = xg and nombre = 'Aliado') * greatest((r->'proyectado'->>'meses')::numeric, 1)), 'Falta el umbral por los meses que cuenta');

  -- Con bienvenida que sigue el próximo mes: Socio Plus ahora y después; ya es lo más alto.
  perform pg_temp.sistema();
  update comisionistas set trato_inicial = 'bienvenida', trato_nivel_id = sp, trato_desde = m,
         trato_hasta = (m + interval '2 months')::date - 1 where persona_id = nina;
  perform pg_temp.como('gaby@tasa.test');
  r := avance_nivel(nina);
  perform pg_temp.igual(r->'actual'->>'nombre' || ' / ' || (r->'proyectado'->>'nombre'), 'Socio Plus / Socio Plus', 'Bienvenida: este mes y el próximo Socio Plus');
  perform pg_temp.igual(r->'especial'->>'tipo', 'bienvenida', 'Con su tasa de bienvenida y su fecha de fin');
  perform pg_temp.igual(r->>'objetivo', null::text, 'Socio Plus es el tope automático: no hay "falta"');

  -- La bienvenida termina este mes: el próximo mes bajaría; lo que falta es para MANTENER Socio Plus.
  perform pg_temp.sistema();
  update comisionistas set trato_hasta = (m + interval '1 month')::date - 1 where persona_id = nina;
  perform pg_temp.como('gaby@tasa.test');
  r := avance_nivel(nina);
  perform pg_temp.igual(r->'actual'->>'nombre', 'Socio Plus', 'Este mes sigue en Socio Plus');
  perform pg_temp.igual(r->'proyectado'->>'nombre' <> 'Socio Plus', true, 'El próximo mes bajaría');
  perform pg_temp.igual(r->'objetivo'->>'tipo' || ' ' || (r->'objetivo'->>'nombre'), 'mantener Socio Plus', 'Lo que falta es para mantener Socio Plus');

  -- Élite manual: no sube ni baja por promedio; no hay "falta".
  perform pg_temp.sistema();
  update comisionistas set trato_inicial = null, trato_nivel_id = null, trato_desde = null, trato_hasta = null,
         porcentaje_forzado = 22, elite_vence = null where persona_id = nina;
  perform pg_temp.como('gaby@tasa.test');
  r := avance_nivel(nina);
  perform pg_temp.igual((r->'actual'->>'porcentaje')::numeric || ' ' || (r->'actual'->>'forzado'), '22.00 true', 'Élite manual: cobra su porcentaje fijo');
  perform pg_temp.igual(r->'especial'->>'tipo', 'elite', 'Marcado como Élite');
  perform pg_temp.igual((r->'proyectado'->>'porcentaje')::numeric, 22.00::numeric, 'El próximo mes sigue en Élite: el promedio no lo mueve');
  perform pg_temp.igual(r->>'objetivo', null::text, 'Sin "falta" para Élite (no depende del promedio)');

  -- Socio Plus es el tope automático: con promedio de sobra, no hay nivel arriba que ganar por promedio.
  perform pg_temp.sistema();
  update comisionistas set porcentaje_forzado = null where persona_id = nina;
  perform pg_temp.pagado(nina, 250000, m);
  perform pg_temp.como('gaby@tasa.test');
  r := avance_nivel(nina);
  perform pg_temp.igual(r->'proyectado'->>'nombre', 'Socio Plus', 'Con 250,000 este mes, el próximo sería Socio Plus');
  perform pg_temp.igual(r->>'objetivo', null::text, 'Socio Plus es el tope automático: no hay "falta"');

  -- Ella ve lo suyo; otro comisionista no.
  perform pg_temp.como('nina.nivel@ref.test');
  perform pg_temp.igual(avance_nivel(nina), r, 'El comisionista ve su propio avance, igual que administración');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.debe_fallar(format('select avance_nivel(%L)', nina), 'Solo el comisionista', 'Otro comisionista no lo ve');
  perform pg_temp.sistema();
end;
$sec$;

-- @@ Honorarios estatus en Notion cuando Tasa causa el pago
-- 0082: al quedar pagado al 100% por crédito o por la comisión descontada/cobrada, Tasa marca "Pagado" para Notion; si
-- se revierte, solo esos regresan a "No Pagado 🔥". Un pago normal no se toca.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  fer   uuid := (select id from personas where correo = 'fer.descuento@ref.test');
  b0    solicitudes%rowtype;
  lote  uuid;
  t1    uuid;
  t2    uuid;
  t3    uuid;
  s     solicitudes%rowtype;
begin
  perform pg_temp.sistema();
  perform pg_temp.igual(hay_conector_notion(xg), true, 'XG sincroniza con Notion');
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;

  -- 1. Crédito al 100%: Pagado, y Tasa recuerda que fue ella.
  insert into compras_paquete (organizacion_id, persona_id, paquete_id, tipo, precio, credito, estado, terminos_version, inicia, vence, pago_fecha, pago_monto)
  values (xg, ana, (select id from paquetes where organizacion_id = xg and clave = 'mensual'), 'compra', 3500, 3850, 'confirmada', 1,
          hoy_mx(), hoy_mx() + 30, hoy_mx(), 3500) returning id into lote;
  insert into movimientos_credito (organizacion_id, persona_id, compra_id, tipo, monto) values (xg, ana, lote, 'carga', 3850);
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, pagar_con_credito, externo_id)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Estatus 1', 'Cliente Estatus Crédito', b0.marca_id, b0.cuenta_receptora_id,
          false, 1000, 'tramite', 'entregado', now(), true, 'cccc0000cccc0000cccc0000cccc0001') returning id into t1;
  select * into s from solicitudes where id = t1;
  perform pg_temp.igual((s.pagado_en is not null) || ' ' || s.honorarios_pagado_por_tasa || ' ' || s.externo_honorarios_estatus || ' ' || s.externo_honorarios_pendiente,
    'true true Pagado true', 'Pagado al 100% con crédito: Tasa marca Pagado para Notion');

  -- Se revierte el pago con crédito: regresa a No Pagado.
  perform pg_temp.como('xchel@arqosuv.com');
  perform revertir_pago((select id from pagos where solicitud_id = t1 and via = 'credito'), 'Prueba de reversa');
  perform pg_temp.sistema();
  select * into s from solicitudes where id = t1;
  perform pg_temp.igual((s.pagado_en is null) || ' ' || s.honorarios_pagado_por_tasa || ' ' || s.externo_honorarios_estatus || ' ' || s.externo_honorarios_pendiente,
    'true false No Pagado 🔥 true', 'Revertido: regresa a No Pagado');

  -- La sincronización lo deja escrito.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select estatus from por_actualizar_honorarios_estatus_afuera(pg_temp.notion_xg()) where solicitud_id = t1), 'No Pagado 🔥',
    'El sync lo tiene por escribir');
  perform registrar_honorarios_estatus_afuera(pg_temp.notion_xg(), t1, 'No Pagado 🔥', null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select externo_honorarios_pendiente from solicitudes where id = t1), false, 'Escrito: ya no está pendiente');

  -- 2. Un pago normal (sin crédito ni acción): Tasa no toca "Honorarios estatus".
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, externo_id)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Estatus 2', 'Cliente Estatus Normal', b0.marca_id, b0.cuenta_receptora_id,
          false, 2000, 'tramite', 'entregado', now(), 'cccc0000cccc0000cccc0000cccc0002') returning id into t2;
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por) values (t2, 'directo', 2000, hoy_mx(), 'REF-N', ana);
  update pagos set estado = 'confirmado' where solicitud_id = t2;
  select * into s from solicitudes where id = t2;
  perform pg_temp.igual((s.pagado_en is not null) || ' ' || s.honorarios_pagado_por_tasa || ' ' || coalesce(s.externo_honorarios_estatus, '-') || ' ' || s.externo_honorarios_pendiente,
    'true false - false', 'Pagado por un pago normal: lo marca el equipo, Tasa no lo toca');

  -- 3. Comisión descontada (A) y pago del neto: Pagado; revertir A: No Pagado.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, externo_id)
  values (fer, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Estatus 3', 'Cliente Estatus A', b0.marca_id, b0.cuenta_receptora_id,
          false, 5000, 'tramite', 'entregado', now(), 'cccc0000cccc0000cccc0000cccc0003') returning id into t3;
  perform pg_temp.como('gaby@tasa.test');
  perform aplicar_modalidad_comision(t3, 'descontada', null);
  perform pg_temp.sistema();
  insert into pagos (solicitud_id, via, monto, fecha_pago, referencia, reportado_por)
  select t3, 'directo', monto_total, hoy_mx(), 'REF-A', fer from solicitudes where id = t3;
  update pagos set estado = 'confirmado' where solicitud_id = t3;
  perform pg_temp.igual((select externo_honorarios_estatus || ' ' || honorarios_pagado_por_tasa from solicitudes where id = t3), 'Pagado true',
    'Con la comisión descontada y el neto pagado: Pagado');
  perform pg_temp.como('gaby@tasa.test');
  perform revertir_modalidad_comision(t3, 'Prueba');
  perform pg_temp.sistema();
  perform pg_temp.igual((select externo_honorarios_estatus || ' ' || honorarios_pagado_por_tasa from solicitudes where id = t3), 'No Pagado 🔥 false',
    'Revertida la acción: No Pagado');
end;
$sec$;

-- @@ Par de compensación en Cobros y Gastos (acción B)
-- 0083: aplicar B deja por crear el par (ingreso y gasto por la comisión retenida); el sync guarda los ids. Revertir B
-- deja por borrarlos; si se revierte antes del sync, ya no se escribe nada. La acción A no crea par.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  fer   uuid := (select id from personas where correo = 'fer.descuento@ref.test');
  b0    solicitudes%rowtype;
  t1    uuid;
  t2    uuid;
  r     record;
begin
  perform pg_temp.sistema();
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, externo_id)
  values (fer, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Compensa 1', 'Cliente Compensa B', b0.marca_id, b0.cuenta_receptora_id,
          false, 8000, 'tramite', 'entregado', now(), 'dddd0000dddd0000dddd0000dddd0001') returning id into t1;

  -- 1. Se aplica B: queda por crear, con el monto de la comisión.
  perform pg_temp.como('gaby@tasa.test');
  perform aplicar_modalidad_comision(t1, 'tomada', null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select externo_compensacion_pendiente from solicitudes where id = t1), 'crear', 'Con B: el par queda por crear');
  perform pg_temp.como('xchel@arqosuv.com');
  select * into r from por_compensar_afuera(pg_temp.notion_xg()) where solicitud_id = t1;
  perform pg_temp.igual(r.accion || ' ' || r.monto, 'crear ' || (select modalidad_monto from solicitudes where id = t1),
    'El sync lo tiene por crear, por el monto retenido');
  perform pg_temp.igual(r.monto > 0, true, 'El monto no es cero');

  -- El sync lo crea y guarda los ids.
  perform registrar_compensacion_afuera(pg_temp.notion_xg(), t1, array['ing1', 'gas1'], null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select array_to_string(externo_compensacion_ids, ',') || ' ' || coalesce(externo_compensacion_pendiente, '-')
                           from solicitudes where id = t1), 'ing1,gas1 -', 'Creado: guarda los ids y ya no está pendiente');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_sin_pagina' and codigo = fer::text and resuelta_en is null)::int, 1,
    'Sin página del comisionista, el gasto sale sin Ext Comisionista y hay alerta para ligarlo');

  -- 2. Se revierte B: queda por borrar, con esos ids.
  perform pg_temp.como('gaby@tasa.test');
  perform revertir_modalidad_comision(t1, 'Prueba de compensación');
  perform pg_temp.sistema();
  perform pg_temp.igual((select externo_compensacion_pendiente from solicitudes where id = t1), 'borrar', 'Revertida B: el par queda por borrar');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select array_to_string(ids, ',') from por_compensar_afuera(pg_temp.notion_xg()) where solicitud_id = t1 and accion = 'borrar'),
    'ing1,gas1', 'El sync sabe cuáles borrar');
  perform registrar_compensacion_afuera(pg_temp.notion_xg(), t1, null, null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select (externo_compensacion_ids is null) || ' ' || coalesce(externo_compensacion_pendiente, '-') from solicitudes where id = t1),
    'true -', 'Borrado: sin ids y sin pendiente');

  -- 3. B y revertir antes del sync: no se escribe nada.
  perform pg_temp.como('gaby@tasa.test');
  perform aplicar_modalidad_comision(t1, 'tomada', null);
  perform revertir_modalidad_comision(t1, 'Antes del sync');
  perform pg_temp.sistema();
  perform pg_temp.igual(coalesce((select externo_compensacion_pendiente from solicitudes where id = t1), '-'), '-',
    'Revertida antes del sync: nada por crear ni borrar');

  -- 4. Un error de Notion deja alerta y no se reintenta solo.
  perform pg_temp.como('gaby@tasa.test');
  perform aplicar_modalidad_comision(t1, 'tomada', null);
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_compensacion_afuera(pg_temp.notion_xg(), t1, null, 'Falta la cuenta');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where solicitud_id = t1 and tipo = 'externo_comision' and resuelta_en is null
                           and mensaje like 'No se pudo crear el par de compensación%')::int, 1, 'Error: alerta para hacerlo a mano');
  perform pg_temp.igual(coalesce((select externo_compensacion_pendiente from solicitudes where id = t1), '-'), '-', 'Y ya no queda pendiente');

  -- 5. La acción A no crea par.
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre, marca_id, cuenta_receptora_id,
                           requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, externo_id)
  values (fer, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Compensa 2', 'Cliente Compensa A', b0.marca_id, b0.cuenta_receptora_id,
          false, 5000, 'tramite', 'entregado', now(), 'dddd0000dddd0000dddd0000dddd0002') returning id into t2;
  perform pg_temp.como('gaby@tasa.test');
  perform aplicar_modalidad_comision(t2, 'descontada', null);
  perform pg_temp.sistema();
  perform pg_temp.igual(coalesce((select externo_compensacion_pendiente from solicitudes where id = t2), '-'), '-', 'Con A: no hay par');
end;
$sec$;


-- @@ Cuenta de demostración
-- 0085: solo admin_org la marca (con motivo y bitácora). No envía solicitudes; fuera de estadísticas, niveles,
-- inactividad, límite de equipos y Notion; ve todas las herramientas. Al quitar la marca vuelve a contar.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  demo  uuid;
  b0    solicitudes%rowtype;
  m     date := mes_de(hoy_mx());
  r     jsonb;
begin
  perform pg_temp.sistema();
  demo := pg_temp.comisionista('Demo Menus');
  insert into auth.users (email) values ('demo.menus@ref.test');
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;

  -- Solo admin_org, con motivo.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select marcar_demo(%L, %L)', demo, 'Para enseñar'), 'Solo admin_org', 'Finanzas no la marca');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar(format('select marcar_demo(%L, %L)', demo, ''), 'motivo', 'Pide motivo');
  perform marcar_demo(demo, 'Solo para enseñar los menús');
  perform pg_temp.sistema();
  perform pg_temp.igual((select es_demo from membresias where persona_id = demo), true, 'Queda marcada');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'membresias' and motivo = 'Cuenta de demostración: Solo para enseñar los menús')::int, 1,
    'Queda en la bitácora con su motivo');
  perform pg_temp.igual((select notion_alta_pendiente from comisionistas where persona_id = demo), false, 'Ya no pide página de Notion');

  -- Candado: no envía solicitudes.
  perform pg_temp.debe_fallar(format($q$insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, cliente_nombre)
                                        values (%L, 'cotizacion', 'portal', %L, 'Calle Demo 1', 'Cliente Demo')$q$, demo, b0.servicio_id),
    'Cuenta de demostración: no envía solicitudes', 'No envía solicitudes');

  -- Fuera de niveles, inactividad, límite de equipos y Notion; ve todas las herramientas.
  insert into niveles_mensuales (organizacion_id, comisionista_id, mes, nivel_id, porcentaje, promedio, meses_considerados, motivo)
  select xg, demo, (m + interval '1 month')::date, id, porcentaje, 0, 0, 'promedio' from niveles where organizacion_id = xg and orden = 1 limit 1;
  perform pg_temp.igual((select count(*) from niveles_mensuales where comisionista_id = demo)::int, 0, 'El cierre no le calcula nivel');
  perform pg_temp.igual(limite_equipos_de(xg, demo), null::integer, 'Sin límite de equipos');
  update membresias set inactiva_desde = now() - interval '1 day' where persona_id = demo;
  perform pg_temp.igual(esta_inactiva(xg, demo), false, 'Nunca queda inactiva');
  update membresias set inactiva_desde = null where persona_id = demo;
  perform pg_temp.igual(herramientas_sin_limite(xg, demo), true, 'Ve todas las herramientas');
  perform avisar_sin_pagina(xg, demo, 'una prueba');
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_sin_pagina' and codigo = demo::text)::int, 0, 'Sin alerta de página de Notion');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from inactividad_org() where persona_id = demo)::int, 0, 'No sale en inactividad');
  perform pg_temp.igual((select count(*) from por_ligar_comisionistas_afuera(pg_temp.notion_xg()) where persona_id = demo)::int, 0,
    'Notion no le crea página');
  perform pg_temp.sistema();
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, creado_en)
  values (xg, demo, 'mapa_catastral', 'consulta', (hoy_mx() + time '12:00') at time zone 'America/Mexico_City');
  perform pg_temp.como('xchel@arqosuv.com');
  r := estadisticas(hoy_mx(), hoy_mx());
  perform pg_temp.igual((select count(*) from jsonb_array_elements(r->'personas') x where x->>'persona_id' = demo::text)::int, 0,
    'No sale en estadísticas');

  -- Al quitar la marca vuelve a contar.
  perform quitar_demo(demo, 'Ya no la uso');
  perform pg_temp.sistema();
  perform pg_temp.igual((select es_demo from membresias where persona_id = demo), false, 'Desmarcada');
  perform pg_temp.igual(limite_equipos_de(xg, demo) is not distinct from (select (limite_equipos ->> 'comisionista')::integer from ajustes where organizacion_id = xg),
    true, 'Vuelve su límite de equipos');
  perform pg_temp.como('xchel@arqosuv.com');
  r := estadisticas(hoy_mx(), hoy_mx());
  perform pg_temp.igual((select count(*) from jsonb_array_elements(r->'personas') x where x->>'persona_id' = demo::text)::int, 1,
    'Vuelve a salir en estadísticas');
  perform pg_temp.sistema();
end;
$sec$;


-- @@ Página de Notion al dar de alta
-- 0085: el alta nueva queda por ligar. El sync crea la página si no hay nombre parecido (queda ligada) o la propone en
-- Hoy; ligarla en la ficha cierra la propuesta. Las páginas ya ligadas a otros no se proponen.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  uno   uuid;
  dos   uuid;
  k     uuid := pg_temp.notion_xg();
  r     record;
begin
  perform pg_temp.sistema();
  uno := pg_temp.comisionista('Alta Nueva Uno');
  dos := pg_temp.comisionista('Alta Nueva Dos');
  perform pg_temp.igual((select notion_alta_pendiente from comisionistas where persona_id = uno), true, 'Al darlo de alta queda por ligar');

  perform pg_temp.como('xchel@arqosuv.com');
  select * into r from por_ligar_comisionistas_afuera(k) where persona_id = uno;
  perform pg_temp.igual(r.nombre, 'Alta Nueva Uno', 'El sync lo tiene por ligar, con su nombre');
  perform pg_temp.igual(r.ligadas is not null, true, 'Y sabe qué páginas ya están ligadas');

  -- Sin parecidos: el sync la crea y queda ligada.
  perform registrar_comisionista_afuera(k, uno, 'AAAA1111-2222-3333-4444-555566667777', 'Alta Nueva Uno', '[]', null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select notion_pagina || ' ' || notion_alta_pendiente from comisionistas where persona_id = uno),
    'aaaa1111222233334444555566667777 false', 'Creada y ligada (sin guiones)');

  -- Con parecidos: se propone en Hoy y no se liga sola.
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_comisionista_afuera(k, dos, null, null, '[{"id": "bbbb", "nombre": "Alta Nueva Dos Catastro"}]', null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select notion_pagina is null and not notion_alta_pendiente from comisionistas where persona_id = dos), true,
    'Con parecidos no se liga sola');
  perform pg_temp.igual((select mensaje like 'Página de Notion por confirmar: Alta Nueva Dos.%"Alta Nueva Dos Catastro"%'
                           from alertas where tipo = 'notion_pagina_propuesta' and codigo = dos::text and resuelta_en is null), true,
    'Se propone en Hoy con la página parecida');

  -- Confirmarla en la ficha (ligar) cierra la propuesta.
  perform pg_temp.como('xchel@arqosuv.com');
  perform ligar_pagina_notion(dos, 'cccc1111222233334444555566667777', 'Alta Nueva Dos Catastro');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_pagina_propuesta' and codigo = dos::text and resuelta_en is null)::int, 0,
    'Ligarla cierra la propuesta');

  -- Error de Notion: alerta para hacerlo a mano.
  update comisionistas set notion_pagina = null, notion_alta_pendiente = true where persona_id = uno;
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_comisionista_afuera(k, uno, null, null, '[]', 'Notion no responde');
  perform pg_temp.sistema();
  perform pg_temp.igual((select mensaje like 'No se pudo crear la página de Notion de Alta Nueva Uno%' from alertas
                          where tipo = 'notion_pagina_propuesta' and codigo = uno::text and resuelta_en is null), true, 'Error: alerta para ligarla a mano');
  update comisionistas set notion_pagina = 'aaaa1111222233334444555566667777' where persona_id = uno;
end;
$sec$;


-- @@ Notion revisa a todos los comisionistas sin página
-- 0086: no solo las altas nuevas. Un comisionista que ya existía sin página entra a la revisión; mientras su
-- propuesta siga abierta en Hoy no se vuelve a buscar; cuentas de demostración y suspendidas, no. Y la cuenta de
-- demostración respeta el tope de seguridad de 200 consultas al día del mapa aunque no tenga límite mensual.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  k     uuid := pg_temp.notion_xg();
  viejo uuid;
  susp  uuid;
  demo  uuid;
begin
  perform pg_temp.sistema();
  viejo := pg_temp.comisionista('Ya Existia Sin Pagina');
  susp := pg_temp.comisionista('Suspendido Sin Pagina');
  demo := pg_temp.comisionista('Otra Demo');
  update comisionistas set notion_alta_pendiente = false where persona_id in (viejo, susp, demo);
  update membresias set activa = false where persona_id = susp;
  update membresias set es_demo = true where persona_id = demo;

  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from por_ligar_comisionistas_afuera(k) where persona_id = viejo)::int, 1,
    'Uno que ya existía sin página entra a la revisión');
  perform pg_temp.igual((select count(*) from por_ligar_comisionistas_afuera(k) where persona_id in (susp, demo))::int, 0,
    'Suspendidos y cuentas de demostración, no');

  -- Con parecidos: propuesta en Hoy; mientras siga abierta, no se vuelve a buscar.
  perform registrar_comisionista_afuera(k, viejo, null, null, '[{"id": "dddd", "nombre": "Ya Existia"}]', null);
  perform pg_temp.igual((select count(*) from por_ligar_comisionistas_afuera(k) where persona_id = viejo)::int, 0,
    'Con su propuesta abierta no se vuelve a buscar');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where tipo = 'notion_pagina_propuesta' and codigo = viejo::text and resuelta_en is null)::int, 1,
    'Sale en Hoy para confirmar');

  -- Ligado a mano entre la lectura y la escritura: el sync no lo pisa.
  update comisionistas set notion_pagina = 'eeee1111222233334444555566667777' where persona_id = viejo;
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_comisionista_afuera(k, viejo, 'ffff1111222233334444555566667777', 'Otra', '[]', null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select notion_pagina from comisionistas where persona_id = viejo), 'eeee1111222233334444555566667777',
    'Lo ligado a mano no se sobrescribe');

  -- Tope de 200 consultas al día del mapa, aunque la cuenta de demostración no tenga límite mensual.
  perform pg_temp.igual((select disponibles from cupo_de(xg, demo, 'mapa_catastral')), null::integer, 'Sin límite mensual');
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, creado_en)
  select xg, demo, 'mapa_catastral', 'consulta', (hoy_mx() + time '12:00') at time zone 'America/Mexico_City' from generate_series(1, 199);
  update herramientas set activa = true where organizacion_id = xg and clave = 'mapa_catastral'; -- otra sección la apagó
  perform pg_temp.igual(catastro_impedimento_de(xg, demo), null::text, 'Con 199 en el día todavía consulta');
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, creado_en)
  values (xg, demo, 'mapa_catastral', 'consulta', (hoy_mx() + time '12:00') at time zone 'America/Mexico_City');
  perform pg_temp.igual(catastro_impedimento_de(xg, demo), 'Llegaste al tope de seguridad de 200 consultas al día. Mañana se reinicia.',
    'Con 200 en el día se detiene, aunque no tenga límite mensual');
  update herramientas set activa = false where organizacion_id = xg and clave = 'mapa_catastral';
end;
$sec$;


-- @@ No es la misma persona: página nueva y no se vuelve a proponer
-- 0087: la propuesta guarda sus parecidas. "No es la misma persona" (solo admin_org) liga la página nueva, cierra la
-- propuesta, deja bitácora y descarta las parecidas: aunque después se quite la página, ya no se proponen.
do $sec$
declare
  k     uuid := pg_temp.notion_xg();
  q     uuid;
  r     record;
begin
  perform pg_temp.sistema();
  q := pg_temp.comisionista('Homonimo Distinto');
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_comisionista_afuera(k, q, null, null,
    '[{"id": "1111aaaa2222bbbb3333cccc4444dddd", "nombre": "Homonimo Distinto Otro"}]', null);
  select * into r from propuestas_notion() where persona_id = q;
  perform pg_temp.igual(r.nombre || ' · ' || (r.candidatos -> 0 ->> 'nombre'), 'Homonimo Distinto · Homonimo Distinto Otro',
    'La propuesta guarda la parecida para ofrecerla con un botón');

  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar(format('select ligar_pagina_nueva_descartando(%L, %L, %L)', q, '9999aaaa2222bbbb3333cccc4444dddd', 'Homonimo Distinto'),
    'Solo admin_org', 'Finanzas no lo hace');
  perform pg_temp.debe_fallar('select * from propuestas_notion()', 'Solo admin_org', 'Ni ve las propuestas');

  perform pg_temp.como('xchel@arqosuv.com');
  perform ligar_pagina_nueva_descartando(q, '9999AAAA-2222-BBBB-3333-CCCC4444DDDD', 'Homonimo Distinto');
  perform pg_temp.sistema();
  perform pg_temp.igual((select notion_pagina || ' · ' || notion_nombre || ' · ' || array_to_string(notion_descartadas, ',') || ' · ' || (notion_candidatos is null)
                           from comisionistas where persona_id = q),
    '9999aaaa2222bbbb3333cccc4444dddd · Homonimo Distinto · 1111aaaa2222bbbb3333cccc4444dddd · true',
    'Liga la página nueva y guarda la parecida como descartada');
  perform pg_temp.igual((select resolucion from alertas where tipo = 'notion_pagina_propuesta' and codigo = q::text),
    'No es la misma persona: página nueva creada y ligada', 'Cierra la propuesta');
  perform pg_temp.igual((select count(*) from bitacora where tabla = 'comisionistas'
                           and motivo = 'Notion: no es la misma persona que "Homonimo Distinto Otro"; página nueva: Homonimo Distinto')::int, 1,
    'Queda en la bitácora');

  -- Aunque después se quite la página, la descartada ya no se propone (el sync la recibe como excluida).
  perform pg_temp.como('xchel@arqosuv.com');
  perform ligar_pagina_notion(q, null, null);
  perform pg_temp.igual((select '1111aaaa2222bbbb3333cccc4444dddd' = any (ligadas) from por_ligar_comisionistas_afuera(k) where persona_id = q), true,
    'La coincidencia descartada no se vuelve a proponer');
  perform pg_temp.sistema();
end;
$sec$;


-- @@ Caja única del mapa: búsquedas, folio real y tope del día
-- 0088: cada búsqueda queda en eventos_uso con su tipo (sin lo escrito). El folio se busca primero en lo guardado; ir
-- a la fuente por un folio no gasta el cupo del mes pero sí cuenta para el tope de 200 al día.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  antes integer;
begin
  perform pg_temp.sistema();
  update herramientas set activa = true where organizacion_id = xg and clave = 'mapa_catastral'; -- otra sección la apagó
  insert into catastro_predios (clave, municipio, extra, consultado_en, consultado_org, demo)
  values ('140100199999001', '14', '{"folio_real": "00123456, 765"}', now(), xg, false)
  on conflict (clave) do update set extra = excluded.extra, demo = false;

  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_folio_guardado('123456'), '140100199999001', 'El folio se encuentra en lo guardado (sin ceros a la izquierda)');
  perform pg_temp.igual(catastro_folio_guardado('765'), '140100199999001', 'También el segundo folio de la lista');
  perform pg_temp.igual(catastro_folio_guardado('999'), null::text, 'Uno que no está: nulo');

  -- El registro: solo el tipo. Un tipo raro no entra.
  perform catastro_registrar_busqueda('domicilio', null, 'ok');
  perform pg_temp.debe_fallar($q$select catastro_registrar_busqueda('texto libre', null, 'ok')$q$, 'Búsqueda inválida', 'Solo los cinco tipos');
  perform pg_temp.sistema();
  perform pg_temp.igual((select codigo || ' ' || coalesce(clave, '-') || ' ' || coalesce(referencia, '-') from eventos_uso
                          where persona_id = ana and evento = 'busqueda' order by id desc limit 1), 'domicilio - -',
    'Queda el tipo, sin lo escrito');

  -- Folio a la fuente: no gasta el cupo del mes, sí cuenta para el tope del día.
  antes := (select usados from cupo_de(xg, ana, 'mapa_catastral'));
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform catastro_registrar_busqueda('folio', 'fuente', 'sin_predio', '16');
  perform pg_temp.sistema();
  -- Las pruebas fijan hoy_mx(): el evento se pasa a ese día.
  update eventos_uso set creado_en = (hoy_mx() + time '12:00') at time zone 'America/Mexico_City'
   where persona_id = ana and evento = 'busqueda' and codigo = 'folio';
  perform pg_temp.igual((select usados from cupo_de(xg, ana, 'mapa_catastral')), antes, 'Buscar un folio no gasta el cupo del mes');
  perform pg_temp.igual(catastro_folios_hoy(xg, ana), 1, 'Pero cuenta para el tope del día');
  perform pg_temp.igual((select referencia from eventos_uso where persona_id = ana and codigo = 'folio' order by id desc limit 1), '16',
    'Con su subdirección');

  -- Con 199 consultas del día más ese folio, llega al tope: ni consulta ni busca folio.
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, creado_en)
  select xg, ana, 'mapa_catastral', 'consulta', (hoy_mx() + time '12:00') at time zone 'America/Mexico_City'
    from generate_series(1, 199 - (select count(*)::int from usos_herramienta where persona_id = ana and herramienta = 'mapa_catastral'
                                     and (creado_en at time zone 'America/Mexico_City')::date = hoy_mx()));
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_pedir_busqueda_folio(), 'Llegaste al tope de seguridad de 200 consultas al día. Mañana se reinicia.',
    'Folio: se detiene en el tope del día');
  perform pg_temp.igual(catastro_impedimento(), 'Llegaste al tope de seguridad de 200 consultas al día. Mañana se reinicia.',
    'Y la consulta también (el folio contó)');
  perform pg_temp.sistema();
  delete from usos_herramienta where persona_id = ana and herramienta = 'mapa_catastral'
     and (creado_en at time zone 'America/Mexico_City')::date = hoy_mx();
  update herramientas set activa = false where organizacion_id = xg and clave = 'mapa_catastral';
  delete from catastro_predios where clave = '140100199999001';
end;
$sec$;


-- @@ Tope de textos del catastro y kardex de textos completados
-- 0090: un predio guardado con "(texto recortado por Tasa)" levanta una alerta (una por predio). Completar un texto
-- que Tasa había cortado a 500 caracteres es ajuste de lector, no cambio de la fuente.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  corto text := repeat('AL NORTE 10.00 M CON LOTE 1; ', 18);
begin
  perform pg_temp.sistema();
  insert into catastro_predios (clave, municipio, extra, consultado_en, consultado_org, demo)
  values ('140100199999002', '14', jsonb_build_object('rppc_medid_colind', repeat('X', 10000) || ' (texto recortado por Tasa)'), now(), xg, false);
  perform pg_temp.igual((select count(*) from alertas where tipo = 'catastro_texto_recortado' and codigo = '140100199999002' and resuelta_en is null)::int, 1,
    'Texto recortado por Tasa: alerta en Hoy');
  update catastro_predios set extra = extra || '{"uso": "HABITACIONAL"}' where clave = '140100199999002';
  perform pg_temp.igual((select count(*) from alertas where tipo = 'catastro_texto_recortado' and codigo = '140100199999002')::int, 1,
    'Una sola alerta abierta por predio');
  perform pg_temp.igual((select mensaje like '%: rppc_medid_colind.%' from alertas where tipo = 'catastro_texto_recortado' and codigo = '140100199999002'), true,
    'Dice qué campo');

  -- Kardex: el texto cortado a 500 que se completa es ajuste de lector; si el texto cambió, es cambio.
  corto := left(corto, 500);
  perform pg_temp.igual(char_length(corto), 500, 'El texto viejo tiene 500');
  perform pg_temp.igual(catastro_ajuste_lector(jsonb_build_object('rppc_medid_colind', corto),
    jsonb_build_object('rppc_medid_colind', corto || ' Y MÁS TEXTO QUE ANTES SE PERDÍA'), array['rppc_medid_colind']), true,
    'Completar un texto cortado a 500: ajuste de lector');
  perform pg_temp.igual(catastro_ajuste_lector(jsonb_build_object('rppc_medid_colind', corto),
    jsonb_build_object('rppc_medid_colind', 'AL SUR ' || corto), array['rppc_medid_colind']), false,
    'Si el texto cambió: es cambio');
  perform pg_temp.igual(catastro_ajuste_lector(jsonb_build_object('rppc_medid_colind', left(corto, 300)),
    jsonb_build_object('rppc_medid_colind', corto), array['rppc_medid_colind']), false,
    'Uno de menos de 500 que crece: es cambio (no lo cortó Tasa)');
  delete from catastro_predios where clave = '140100199999002';
  delete from alertas where codigo = '140100199999002';
end;
$sec$;


-- @@ Agenda privada, fechas de Notion y liga de calendario
-- 0091: la agenda es solo de su dueño (ni staff ni "ver como" la leen); nace apagada; los eventos de Tasa salen de sus
-- trámites; la liga de calendario lleva folio y municipio, nunca el cliente; administración solo ve conteos.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  ana   uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  b0    solicitudes%rowtype;
  t1    uuid;
  k1    uuid;
  token text;
  viejo text;
  r     record;
  v     uuid;
begin
  perform pg_temp.sistema();
  -- Nace apagada para comisionistas: en XG solo admin_org.
  perform pg_temp.igual((select activa::text || ' ' || array_to_string(roles, ',') from herramientas where organizacion_id = xg and clave = 'agenda'),
    'true admin_org', 'En XG, solo admin_org tiene la agenda');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$insert into agenda_tareas (texto, fecha) values ('No debería', hoy_mx())$q$, 'row-level security',
    'Apagada para comisionistas: no escribe');

  -- La encendemos para comisionistas (solo esta prueba).
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org', 'comisionista'] where organizacion_id = xg and clave = 'agenda';

  -- 1b. Fechas de Notion.
  select * into b0 from solicitudes where organizacion_id = xg and marca_id is not null and cuenta_receptora_id is not null limit 1;
  insert into solicitudes (comisionista_id, tipo, origen, servicio_id, inmueble_direccion, inmueble_municipio, cliente_nombre, marca_id,
                           cuenta_receptora_id, requiere_factura, monto_honorarios, estado, estatus_publico, aceptada_en, externo_id, folio)
  values (ana, 'tramite_directo', 'admin', b0.servicio_id, 'Calle Agenda 1', 'Corregidora', 'Cliente Secreto Agenda', b0.marca_id,
          b0.cuenta_receptora_id, false, 3000, 'tramite', 'visita_agendada', now(), 'aaaa1111aaaa1111aaaa1111aaaa1111', 'MGP-2026-0991')
  returning id into t1;
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_fechas_afuera(pg_temp.notion_xg(), 'aaaa1111-aaaa-1111-aaaa-1111aaaa1111', (hoy_mx() + 1)::text || 'T10:15:00.000-06:00', hoy_mx() + 4);
  perform pg_temp.sistema();
  perform pg_temp.igual((select to_char(visita_en at time zone 'America/Mexico_City', 'HH24:MI') || ' ' || visita_con_hora || ' ' || (fecha_compromiso - hoy_mx())
                           from solicitudes where id = t1), '10:15 true 4', 'Visita con hora y fecha compromiso desde Notion (id con o sin guiones)');
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_fechas_afuera(pg_temp.notion_xg(), 'aaaa1111aaaa1111aaaa1111aaaa1111', hoy_mx()::text, null);
  perform pg_temp.sistema();
  perform pg_temp.igual((select to_char(visita_en at time zone 'America/Mexico_City', 'HH24:MI') || ' ' || visita_con_hora || ' ' || coalesce(fecha_compromiso::text, '-')
                           from solicitudes where id = t1), '00:00 false -', 'Solo fecha: sin hora; y si allá la borran, aquí también');
  perform pg_temp.como('xchel@arqosuv.com');
  perform registrar_fechas_afuera(pg_temp.notion_xg(), 'aaaa1111aaaa1111aaaa1111aaaa1111', (hoy_mx() + 1)::text || 'T10:15:00-06:00', hoy_mx() + 4);

  -- 1a. Ana escribe su agenda.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  insert into agenda_contactos (nombre, telefono, seguimiento_en) values ('Contacto de Ana', '4420000000', hoy_mx()) returning id into k1;
  insert into agenda_citas (inicia, titulo, contacto_id, solicitud_id) values (now() + interval '2 hours', 'Cita privada de Ana', k1, t1);
  insert into agenda_tareas (texto, fecha) values ('Tarea de ayer', hoy_mx() - 1), ('Tarea de hoy', hoy_mx());
  perform pg_temp.igual((select count(*) from agenda_tareas)::int, 2, 'Ana ve sus tareas');

  -- Lo ligado tiene que ser suyo.
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org', 'comisionista'] where organizacion_id = xg and clave = 'agenda';
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.debe_fallar(format($q$insert into agenda_citas (inicia, titulo, contacto_id) values (now(), 'x', %L)$q$, k1), 'no es tuyo',
    'No se liga el contacto de otra persona');
  perform pg_temp.debe_fallar(format($q$insert into agenda_tareas (texto, solicitud_id) values ('x', %L)$q$, t1), 'no es tuyo',
    'Ni un trámite que no es suyo');

  -- Privada: otro comisionista, staff y "ver como" no la ven.
  perform pg_temp.igual((select count(*) from agenda_citas)::int + (select count(*) from agenda_contactos)::int, 0, 'Otro comisionista no ve nada');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from agenda_citas where titulo = 'Cita privada de Ana')::int, 0, 'admin_org no ve la agenda de Ana');
  perform pg_temp.como('gaby@tasa.test');
  v := iniciar_ver_como(ana);
  perform set_config('request.headers', json_build_object('x-tasa-ver-como', ana)::text, true);
  perform pg_temp.igual(mi_persona_id(), ana, 'En "ver como" la base responde como Ana…');
  perform pg_temp.igual((select count(*) from agenda_citas)::int + (select count(*) from agenda_tareas)::int, 0, '…pero su agenda no aparece');
  perform pg_temp.igual((select count(*) from agenda_eventos_tasa(hoy_mx() - 5, hoy_mx() + 30))::int, 0, 'Ni sus eventos');
  perform set_config('request.headers', '', true);
  perform cerrar_ver_como();

  -- Eventos de Tasa: visita con hora y entrega, sin el cliente en el título; por cobrar; cierre y pago.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  select * into r from agenda_eventos_tasa(hoy_mx() + 1, hoy_mx() + 1) where tipo = 'visita' and solicitud_id = t1;
  perform pg_temp.igual(r.titulo || ' · ' || r.hora::text, 'Visita MGP-2026-0991 · Corregidora · 10:15:00', 'La visita con su hora');
  perform pg_temp.igual(r.detalle, 'Cliente Secreto Agenda', 'El cliente solo como detalle (en Tasa)');
  perform pg_temp.igual((select titulo from agenda_eventos_tasa(hoy_mx() + 4, hoy_mx() + 4) where tipo = 'entrega' and solicitud_id = t1),
    'Entrega MGP-2026-0991 · Corregidora', 'La entrega comprometida');
  perform pg_temp.igual((select count(*) from agenda_eventos_tasa(mes_de(hoy_mx()), (mes_de(hoy_mx()) + interval '1 month' - interval '1 day')::date)
                           where tipo = 'cierre')::int, 1, 'El cierre del mes');
  -- admin_org ve las visitas de toda la organización (para la oficina).
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from agenda_eventos_tasa(hoy_mx() + 1, hoy_mx() + 1) where solicitud_id = t1)::int, 1,
    'admin_org ve la visita en su agenda');

  -- 1c. Liga de calendario: el token una vez; la base solo guarda la huella; lleva folio y municipio, no el cliente.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  token := generar_liga_calendario();
  perform pg_temp.igual(token ~ '^[0-9a-f]{64}$', true, 'Token de 64 caracteres');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from calendario_ligas where token_huella = token)::int, 0, 'No se guarda el token, solo su huella');
  perform pg_temp.igual((select count(*) from agenda_ics(token) where titulo = 'Visita MGP-2026-0991 · Corregidora')::int, 1, 'La liga trae la visita');
  perform pg_temp.igual((select count(*) from agenda_ics(token) where titulo like '%Secreto%')::int, 0, 'Sin el nombre del cliente');
  perform pg_temp.igual((select count(*) from agenda_ics(token) where tipo = 'cobrar')::int, 0, 'Ni "por cobrar" (no tiene fecha)');
  perform pg_temp.igual((select ultimo_uso_en is not null from calendario_ligas where persona_id = ana and revocada_en is null), true, 'Se anota el último uso');
  viejo := token;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select * from agenda_ics(%L)', viejo), 'permission denied', 'Con sesión no se lee la liga (solo el servidor)');
  token := generar_liga_calendario();
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from agenda_ics(viejo))::int, 0, 'Al regenerar, la liga anterior ya no da nada');
  perform pg_temp.igual((select count(*) from agenda_ics(token))::int > 0, true, 'La nueva sí');
  -- Con la herramienta apagada, la liga tampoco da nada.
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave = 'agenda';
  perform pg_temp.igual((select count(*) from agenda_ics(token))::int, 0, 'Apagada la agenda, la liga queda vacía');
  update herramientas set roles = array['admin_org', 'comisionista'] where organizacion_id = xg and clave = 'agenda';

  -- Métricas: solo administración y solo conteos.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar(format('select * from agenda_metricas(%L, %L)', hoy_mx() - 30, hoy_mx() + 30), 'Solo administración', 'El comisionista no ve métricas');
  perform pg_temp.como('gaby@tasa.test');
  select * into r from agenda_metricas(hoy_mx() - 30, hoy_mx() + 30) where persona_id = ana;
  perform pg_temp.igual(r.citas || ' ' || r.tareas || ' ' || r.contactos, '1 2 1', 'Finanzas ve cuántas citas, tareas y contactos (sin contenido)');

  -- Limpieza: tareas hechas y citas de hace más de 12 meses.
  perform pg_temp.sistema();
  insert into agenda_tareas (organizacion_id, persona_id, texto, fecha, hecha_en) values (xg, ana, 'Vieja', hoy_mx() - 400, now() - interval '13 months');
  insert into agenda_citas (organizacion_id, persona_id, inicia, titulo) values (xg, ana, now() - interval '13 months', 'Cita vieja');
  perform limpiar_agenda();
  perform pg_temp.igual((select count(*) from agenda_tareas where texto = 'Vieja')::int + (select count(*) from agenda_citas where titulo = 'Cita vieja')::int, 0,
    'Lo de hace más de 12 meses se borra');
  perform pg_temp.igual((select count(*) from agenda_tareas where persona_id = ana)::int, 2, 'Lo reciente se queda');

  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave = 'agenda';
end;
$sec$;


-- @@ Horario de la jornada (0092)
-- Cada persona ajusta su jornada; es privada como el resto de la agenda; al menos 4 horas.
do $sec$
declare
  xg uuid := pg_temp.xg();
begin
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org', 'comisionista'] where organizacion_id = xg and clave = 'agenda';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  insert into agenda_ajustes (jornada_inicia, jornada_termina) values (8, 19);
  perform pg_temp.igual((select jornada_inicia || '-' || jornada_termina from agenda_ajustes), '8-19', 'Ana guarda su horario');
  perform pg_temp.debe_fallar($q$update agenda_ajustes set jornada_inicia = 17$q$, 'check', 'La jornada dura al menos 4 horas');
  perform pg_temp.como('xchel+beto@arqosuv.com');
  perform pg_temp.igual((select count(*) from agenda_ajustes)::int, 0, 'Otro comisionista no ve el horario de Ana');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select count(*) from agenda_ajustes)::int, 0, 'admin_org tampoco');
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave = 'agenda';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from agenda_ajustes)::int, 0, 'Con la agenda apagada, ni ella');
end;
$sec$;

-- @@ Agenda: palomear no borra; borrar se puede deshacer (0093)
do $sec$
declare
  xg uuid := pg_temp.xg();
  t1 uuid;
  t2 uuid;
begin
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org', 'comisionista'] where organizacion_id = xg and clave = 'agenda';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  insert into agenda_tareas (texto, fecha) values ('Para después 0093', null) returning id into t1;
  insert into agenda_tareas (texto, fecha) values ('Para hoy 0093', hoy_mx()) returning id into t2;
  update agenda_tareas set hecha_en = now() where id in (t1, t2);
  perform pg_temp.igual((select count(*) from agenda_tareas where id in (t1, t2) and hecha_en is not null)::int, 2, 'Palomear (en las dos listas) deja la tarea, solo hecha');
  update agenda_tareas set eliminada_en = now() where id = t1;
  perform pg_temp.igual((select count(*) from agenda_tareas where id = t1)::int, 1, 'Borrar solo la marca eliminada');
  update agenda_tareas set eliminada_en = null where id = t1;
  perform pg_temp.igual((select eliminada_en is null from agenda_tareas where id = t1), true, 'Deshacer la regresa');
  perform pg_temp.sistema();
  update agenda_tareas set eliminada_en = now() - interval '31 days' where id = t1;
  update agenda_tareas set eliminada_en = now() - interval '5 days' where id = t2;
  perform limpiar_agenda();
  perform pg_temp.igual((select count(*) from agenda_tareas where id = t1)::int, 0, 'A los 30 días la limpieza la quita');
  perform pg_temp.igual((select count(*) from agenda_tareas where id = t2)::int, 1, 'Antes de 30 días sigue recuperable');
  delete from agenda_tareas where id = t2;
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave = 'agenda';
end;
$sec$;

-- @@ Bitácora en páginas de 100 (0094)
do $sec$
declare
  xg uuid := pg_temp.xg();
  p1 jsonb;
  p2 jsonb;
begin
  perform pg_temp.sistema();
  insert into bitacora (accion, tabla, registro_id, despues, creado_en)
  select 'INSERT', 'prueba_paginas', g::text, jsonb_build_object('organizacion_id', xg, 'n', g),
         (hoy_mx() + time '12:00') at time zone 'America/Mexico_City' from generate_series(1, 130) g;
  perform pg_temp.como('xchel@arqosuv.com');
  p1 := bitacora_org(hoy_mx(), hoy_mx(), null, 'prueba_paginas');
  perform pg_temp.igual(jsonb_array_length(p1->'filas'), 100, 'Primera página: 100 cambios');
  perform pg_temp.igual((p1->>'hay_mas')::boolean, true, 'Avisa que hay más');
  p2 := bitacora_org(hoy_mx(), hoy_mx(), null, 'prueba_paginas', ((p1->'filas'->99)->>'id')::bigint);
  perform pg_temp.igual(jsonb_array_length(p2->'filas'), 30, 'La segunda página trae los 30 restantes');
  perform pg_temp.igual((p2->>'hay_mas')::boolean, false, 'Y ya no hay más');
  perform pg_temp.igual((select count(*) from jsonb_array_elements(p1->'filas') a, jsonb_array_elements(p2->'filas') b where a->>'id' = b->>'id')::int, 0,
    'Ningún cambio se repite entre páginas');
  perform pg_temp.igual((p1->'tablas') ? 'prueba_paginas', true, 'La lista de tablas sale del índice');
  perform pg_temp.sistema();
  delete from bitacora where tabla = 'prueba_paginas';
end;
$sec$;

-- @@ Capas del mapa por capa y cuenta de prueba sin trabajos (0095)
-- Mosaicos: el permiso de siempre en cada petición, con capa de una lista fija; el límite de 600 por hora es por capa.
-- Cuenta de prueba (es_demo): no recibe un trabajo ni al reasignarlo, y no sale en el resumen de comisionistas.
do $sec$
declare
  xg    uuid := pg_temp.xg();
  yo    uuid;
  prueba uuid;
  b0    solicitudes%rowtype;
begin
  perform pg_temp.sistema();
  update cupos_herramienta set cantidad = null where organizacion_id = xg and herramienta like 'mapa_catastral%';
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'admin_marca', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  select id into yo from personas where correo = 'xchel@arqosuv.com';
  delete from catastro_mosaicos where persona_id = yo;

  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico('ejidos'), 'ok', 'admin_org: mosaicos de ejidos sí');
  perform pg_temp.igual(catastro_permiso_mosaico('construcciones'), 'ok', 'admin_org: construcciones sí');
  perform pg_temp.igual(catastro_permiso_mosaico('otra_cosa'), 'capa', 'Una capa fuera de la lista: no');
  perform pg_temp.igual(catastro_permiso_mosaico(), 'ok', 'Sin capa: predios, como antes');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico('ejidos'), 'rol', 'Comisionista: ni ejidos (403)');
  perform pg_temp.igual(catastro_permiso_mosaico('uso_suelo'), 'rol', 'Comisionista: ni uso de suelo (403)');
  perform pg_temp.como(null);
  perform pg_temp.debe_fallar($q$select catastro_permiso_mosaico('ejidos')$q$, 'permission denied', 'Sin sesión: ni la función');

  -- El límite es por capa: 600 de predios no frenan los de ejidos.
  perform pg_temp.sistema();
  update catastro_mosaicos set cantidad = 600 where persona_id = yo and capa = 'predios';
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico('predios'), 'limite', 'Predios: el 601 de la hora, 429');
  perform pg_temp.igual(catastro_permiso_mosaico('ejidos'), 'ok', 'Ejidos sigue: su propio conteo');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from catastro_mosaicos where persona_id = yo)::int, 3, 'Un renglón por capa en la hora');
  perform pg_temp.igual((select sum(mosaicos) from catastro_mosaicos_por_dia(current_date - 1) where capa = 'ejidos')::int >= 2, true,
    'El reporte por día y capa');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar($q$select * from catastro_mosaicos_por_dia(current_date)$q$, 'permission denied', 'El reporte, solo la plataforma');

  -- Cuenta de prueba.
  perform pg_temp.sistema();
  prueba := pg_temp.comisionista('Prueba Comisionista Mapa');
  perform pg_temp.como('xchel@arqosuv.com');
  perform marcar_demo(prueba, 'Cuenta de prueba para capturas y humo');
  perform pg_temp.igual((select count(*) from resumen_comisionistas() where persona_id = prueba)::int, 0, 'No sale en el resumen de comisionistas');
  perform pg_temp.igual((select count(*) from resumen_comisionistas())::int > 0, true, 'Los demás sí salen');
  perform pg_temp.sistema();
  select * into b0 from solicitudes where organizacion_id = xg and comisionista_id is not null and comisionista_id <> prueba limit 1;
  perform pg_temp.debe_fallar(format('update solicitudes set comisionista_id = %L where id = %L', prueba, b0.id), 'no recibe trabajos',
    'No recibe un trabajo existente (asignar, importar o a mano)');
  perform pg_temp.igual((select comisionista_id from solicitudes where id = b0.id), b0.comisionista_id, 'El trabajo sigue con su comisionista');
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$sec$;

-- @@ Tope de mosaicos del día y la cuenta de prueba fuera del consumo (0096)
-- 2,000 mosaicos por persona al día sumando capas; el de otra persona no cuenta. El reporte de consumo no cuenta las
-- cuentas de prueba. Las consultas de la cuenta de prueba no suman al tope de 200 de un comisionista real (es por persona).
do $sec$
declare
  xg     uuid := pg_temp.xg();
  yo     uuid;
  ana    uuid;
  prueba uuid;
begin
  perform pg_temp.sistema();
  update cupos_herramienta set cantidad = null where organizacion_id = xg and herramienta like 'mapa_catastral%';
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'admin_marca', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  select id into yo from personas where correo = 'xchel@arqosuv.com';
  select id into ana from personas where correo = 'xchel+ana@arqosuv.com';
  delete from catastro_mosaicos where persona_id = yo;
  -- 1,999 en el día repartidos en capas y horas (ninguna llega a 600 por hora).
  insert into catastro_mosaicos (organizacion_id, persona_id, hora, capa, cantidad)
  values (xg, yo, date_trunc('hour', now()) - interval '1 hour', 'predios', 500), (xg, yo, date_trunc('hour', now()) - interval '1 hour', 'ejidos', 500),
         (xg, yo, date_trunc('hour', now()), 'construcciones', 500), (xg, yo, date_trunc('hour', now()), 'colonias', 499);
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico('manzanas'), 'ok', 'El mosaico 2,000 del día sí');
  perform pg_temp.igual(catastro_permiso_mosaico('manzanas'), 'tope_dia', 'El 2,001: tope del día (429)');
  perform pg_temp.igual(catastro_permiso_mosaico('predios'), 'tope_dia', 'El tope es de todas las capas');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(catastro_permiso_mosaico('manzanas'), 'ok', 'El tope es por persona');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from eventos_uso where persona_id = yo and codigo = 'tope_dia_mosaicos')::int, 1,
    'La denegación queda registrada una vez');
  -- Del día anterior no cuenta (aunque esté en la base).
  update catastro_mosaicos set hora = hora - interval '2 days' where persona_id = yo;
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_permiso_mosaico('manzanas'), 'ok', 'Al día siguiente se reinicia');

  -- Reporte de consumo: la cuenta de prueba no cuenta.
  perform pg_temp.sistema();
  prueba := pg_temp.comisionista('Prueba Consumo');
  perform pg_temp.como('xchel@arqosuv.com');
  perform marcar_demo(prueba, 'Cuenta de prueba');
  perform pg_temp.sistema();
  insert into catastro_mosaicos (organizacion_id, persona_id, hora, capa, cantidad) values (xg, prueba, date_trunc('hour', now()), 'uso_suelo', 77);
  perform pg_temp.igual((select coalesce(sum(mosaicos), 0) from catastro_mosaicos_por_dia(current_date - 1) where capa = 'uso_suelo')::int, 0,
    'El reporte de consumo no cuenta la cuenta de prueba');

  -- Tope de 200 consultas: por persona. Las 200 de la cuenta de prueba no tocan el de Ana.
  insert into usos_herramienta (organizacion_id, persona_id, herramienta, modo, creado_en)
  select xg, prueba, 'mapa_catastral', 'consulta', (hoy_mx() + time '12:00') at time zone 'America/Mexico_City' from generate_series(1, 200);
  perform pg_temp.igual(catastro_impedimento_de(xg, prueba), 'Llegaste al tope de seguridad de 200 consultas al día. Mañana se reinicia.',
    'La cuenta de prueba llega a su propio tope');
  perform pg_temp.igual(coalesce(catastro_impedimento_de(xg, ana), '') like '%200 consultas%', false, 'Ana no: sus 200 son solo suyas');
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$sec$;

-- @@ DXF con construcciones solo para admin_org y equipo (0097)
-- catastro_dxf dice si el archivo lleva construcciones: sí a admin_org y equipo; no a comisionista ni finanzas, aunque
-- estén autorizados. El saldo y el tope siguen igual.
do $sec$
declare
  xg   uuid := pg_temp.xg();
  ana  uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  gaby uuid := (select id from personas where correo = 'gaby@tasa.test');
  eq   uuid := (select id from personas where correo = 'xchel+equipo-mos@arqosuv.com');
  geo  jsonb := '{"type":"Polygon","coordinates":[[[-100.3923,20.5928],[-100.3921,20.5928],[-100.3921,20.59295],[-100.3923,20.59295],[-100.3923,20.5928]]]}';
begin
  perform pg_temp.sistema();
  insert into membresias (persona_id, organizacion_id, rol) values (eq, xg, 'equipo') on conflict do nothing;
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  insert into catastro_predios (clave, municipio, geometria, consultado_en) values ('140100000000081', '14', geo, now());
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000081')->>'construcciones', 'true', 'admin_org: con construcciones');
  perform dxf_autorizar(ana, 2, 'Prueba 0097');
  perform dxf_autorizar(gaby, 2, 'Prueba 0097');
  perform dxf_autorizar(eq, 2, 'Prueba 0097');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000081')->>'construcciones', 'true', 'equipo autorizado: con construcciones');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_dxf('140100000000081')->>'construcciones', 'false', 'comisionista autorizado: solo polígono');
  perform pg_temp.igual((select saldo from dxf_autorizaciones where persona_id = ana), 1, 'El comisionista sigue gastando su saldo (1 por descarga)');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(catastro_dxf('140100000000081')->>'construcciones', 'false', 'finanzas autorizada: solo polígono');
  perform pg_temp.sistema();
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$sec$;

-- @@ Descarga por zona y alerta de bloqueo de la fuente (0098)
-- Solo admin_org; el equipo con el interruptor de Ajustes; nunca comisionistas. 500 m por lado. Una a la vez por
-- organización. 5 al día por persona y 20 por organización. 10 DXF por zona (se devuelven si falla). 403/429 de la fuente:
-- alerta al momento, una sola abierta.
do $sec$
declare
  xg  uuid := pg_temp.xg();
  ana uuid := (select id from personas where correo = 'xchel+ana@arqosuv.com');
  eq  uuid := (select id from personas where correo = 'xchel+equipo-mos@arqosuv.com');
  yo  uuid := (select id from personas where correo = 'xchel@arqosuv.com');
  r   jsonb;
  z   uuid;
begin
  perform pg_temp.sistema();
  insert into membresias (persona_id, organizacion_id, rol) values (eq, xg, 'equipo') on conflict do nothing;
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  delete from catastro_zonas;

  -- admin_org: sí, sin cobro. Lados de más de 500 m o fuera de Querétaro: no.
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_zona_estado()->>'puede', 'true', 'admin_org puede bajar zonas');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350501, 2287100)->>'estado', '400', 'Un lado de más de 500 m: no');
  perform pg_temp.igual(catastro_zona_pedir(100000, 2287000, 100400, 2287400)->>'estado', '400', 'Fuera de Querétaro: no');
  r := catastro_zona_pedir(350000, 2287000, 350500, 2287500);
  z := (r->>'id')::uuid;
  perform pg_temp.igual(z is not null, true, 'admin_org: 500 x 500 m (25 ha) sí');
  perform pg_temp.igual((select hectareas || '/' || dxf_cobrados from catastro_zonas where id = z), '25.0000/0', '25 ha, admin_org sin cobro');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'estado', '429', 'Una zona a la vez por organización');
  perform catastro_zona_terminar(z, true, null, 120, 80, 4000);
  perform pg_temp.igual((select estado || '/' || predios from catastro_zonas where id = z), 'ok/120', 'Termina con sus conteos');
  perform pg_temp.igual((select count(*) from eventos_uso where herramienta = 'mapa_catastral_zona' and persona_id = yo and resultado = 'ok'),
    1::bigint, 'Queda en la bitácora de uso aunque sea admin_org');

  -- Comisionista: nunca. Equipo: no hasta prender el interruptor; luego cuesta 10 DXF y se devuelven si falla.
  perform dxf_autorizar(ana, 30, 'Prueba 0098');
  perform dxf_autorizar(eq, 15, 'Prueba 0098');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'estado', '403', 'Comisionista: no');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'estado', '403', 'Equipo con el interruptor apagado: no');
  perform pg_temp.debe_fallar($q$select guardar_zona_dxf_equipo(true)$q$, 'Solo admin_org', 'Solo admin_org mueve el interruptor');
  perform pg_temp.como('xchel@arqosuv.com');
  perform guardar_zona_dxf_equipo(true);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'estado', '403', 'Comisionista sigue sin zonas con el interruptor prendido');
  perform pg_temp.como('xchel+equipo-mos@arqosuv.com');
  z := (catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'id')::uuid;
  perform pg_temp.igual((select saldo from dxf_autorizaciones where persona_id = eq), 5, 'La zona cuesta 10 DXF');
  perform catastro_zona_terminar(z, false, 'paso_2_tiempo');
  perform pg_temp.igual((select saldo from dxf_autorizaciones where persona_id = eq), 15, 'Si la fuente falla, se devuelven');
  z := (catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'id')::uuid;
  perform catastro_zona_terminar(z, true, null, 10, 5);
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'estado', '429', 'Con 5 DXF no alcanza para otra zona');

  -- Topes del día: 5 por persona (cuenta cada intento), 20 por organización.
  perform pg_temp.sistema();
  insert into catastro_zonas (organizacion_id, persona_id, x0, y0, x1, y1, hectareas, estado)
  select xg, yo, 350000, 2287000, 350100, 2287100, 1, 'ok' from generate_series(1, 4);
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'estado', '429', 'Quinto intento del día de la persona: tope');
  perform pg_temp.sistema();
  update catastro_zonas set persona_id = null where persona_id = yo;
  insert into catastro_zonas (organizacion_id, persona_id, x0, y0, x1, y1, hectareas, estado)
  select xg, null, 350000, 2287000, 350100, 2287100, 1, 'ok' from generate_series(1, 13);
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual(catastro_zona_pedir(350000, 2287000, 350100, 2287100)->>'error',
    'Tu organización llegó al tope de 20 zonas al día. Mañana se reinicia.', 'Tope de 20 por organización');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from catastro_zonas_por_dia(current_date - 1)) >= 1, true, 'Reporte de consumo de zonas');

  -- 403/429 de la fuente: alerta al momento, una sola abierta; otra falla no.
  delete from alertas where tipo = 'catastro_bloqueo';
  perform pg_temp.como('xchel@arqosuv.com');
  perform catastro_aviso_fuente('mosaicos', 500);
  perform catastro_aviso_fuente('mapa', 429);
  perform catastro_aviso_fuente('zona', 403);
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where tipo = 'catastro_bloqueo' and resuelta_en is null), 1::bigint,
    'Un 403/429 abre una alerta de bloqueo (una sola)');
  perform pg_temp.igual((select mensaje like 'La fuente catastral respondió 429%' from alertas where tipo = 'catastro_bloqueo'), true,
    'La alerta dice qué respondió');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from catastro_zonas), 0::bigint, 'El comisionista no ve zonas ajenas');
  perform pg_temp.sistema();
  delete from alertas where tipo = 'catastro_bloqueo';
  delete from catastro_zonas;
  update ajustes set zona_dxf_equipo = false where organizacion_id = xg;
  update herramientas set roles = array['admin_org'] where organizacion_id = xg and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$sec$;

-- @@ Correo de bloqueo de la fuente: solo a XG, uno al día (0099)
-- Al abrirse la alerta de bloqueo, catastro_aviso_fuente dice a quién mandar el correo: la cuenta admin_org de XG con
-- super_plataforma. Con la alerta ya abierta, no. Cerrada y vuelta a abrir el mismo día, tampoco (uno al día).
do $sec$
declare
  r jsonb;
begin
  perform pg_temp.sistema();
  update herramientas set activa = true, roles = array['admin_org', 'finanzas', 'equipo', 'comisionista']
   where organizacion_id = pg_temp.xg() and clave in ('mapa_catastral', 'mapa_catastral_pdf');
  delete from alertas where tipo = 'catastro_bloqueo';
  delete from catastro_bloqueo_correos;
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_aviso_fuente('mosaicos', 500), null::jsonb, 'Otra falla (no 403/429): sin correo');
  r := catastro_aviso_fuente('mosaicos', 429);
  perform pg_temp.igual(r->>'correo', 'xchel@arqosuv.com', 'Al abrirse la alerta: correo solo a XG (admin_org con super_plataforma)');
  perform pg_temp.igual(r->>'mensaje' like 'La fuente catastral respondió 429%', true, 'El correo lleva lo que respondió');
  perform pg_temp.igual(catastro_aviso_fuente('mapa', 403), null::jsonb, 'Con la alerta abierta: sin otro correo');
  perform pg_temp.sistema();
  update alertas set resuelta_en = now(), resolucion = 'prueba' where tipo = 'catastro_bloqueo';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(catastro_aviso_fuente('zona', 429), null::jsonb, 'Cerrada y reabierta el mismo día: sin segundo correo');
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from alertas where tipo = 'catastro_bloqueo' and resuelta_en is null), 1::bigint,
    'La alerta sí se vuelve a abrir en Hoy');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.debe_fallar($q$select count(*) from catastro_bloqueo_correos$q$, 'permission denied', 'Nadie lee el registro de correos');
  perform pg_temp.sistema();
  delete from alertas where tipo = 'catastro_bloqueo';
  delete from catastro_bloqueo_correos;
  update herramientas set roles = array['admin_org'] where organizacion_id = pg_temp.xg() and clave in ('mapa_catastral', 'mapa_catastral_pdf');
end;
$sec$;

-- @@ Ficha de captación y checklist: catálogo, uso, servicios y fecha del checklist (0100)
do $sec$
declare
  xg uuid := pg_temp.xg();
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(clave || ':' || activa, ',' order by clave) from herramientas
                          where organizacion_id = xg and clave in ('ficha_captacion', 'checklist_documentos')),
    'checklist_documentos:true,ficha_captacion:true', 'XG: ficha y checklist encendidas');
  perform pg_temp.igual((select count(*) from servicios where organizacion_id = xg and nombre_notion in
    ('Certificado de Libertad de Gravamen', 'Justipreciación de Rentas', 'Régimen en Condominio')), 3::bigint, 'XG: los 3 servicios nuevos con su nombre en Notion');
  -- El comisionista tiene la ficha (sin niveles) y registra su uso; una herramienta que no tiene, no.
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(exists (select 1 from mis_herramientas() where clave = 'ficha_captacion'), true, 'El comisionista ve la ficha');
  perform registrar_uso_herramienta('ficha_captacion', 'acceso');
  perform registrar_uso_herramienta('ficha_captacion', 'pdf');
  perform registrar_uso_herramienta('contrato_arrendamiento', 'acceso');
  perform registrar_uso_herramienta('ficha_captacion', 'borrar todo');
  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(herramienta || ':' || evento, ',' order by id) from eventos_uso
                          where persona_id = (select id from personas where correo = 'xchel+ana@arqosuv.com')
                            and herramienta in ('ficha_captacion', 'contrato_arrendamiento')),
    'ficha_captacion:acceso,ficha_captacion:pdf', 'Solo se registra el uso de lo que tiene, y solo abrir y PDF');
  -- Por nivel: con niveles que no son el suyo, ya no la ve.
  update herramientas set niveles = array[gen_random_uuid()] where organizacion_id = xg and clave = 'ficha_captacion';
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(exists (select 1 from mis_herramientas() where clave = 'ficha_captacion'), false, 'Con otro nivel, el comisionista no la ve');
  perform pg_temp.sistema();
  update herramientas set niveles = null where organizacion_id = xg and clave = 'ficha_captacion';
  -- Fecha de revisión del checklist: solo admin_org, nunca futura.
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.debe_fallar($q$select guardar_checklist_revisado(date '2026-11-01')$q$, 'Solo admin_org', 'Finanzas no cambia la fecha');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.debe_fallar($q$select guardar_checklist_revisado(current_date + 30)$q$, 'futura', 'No se acepta una fecha futura');
  perform guardar_checklist_revisado(date '2026-11-20');
  perform pg_temp.sistema();
  perform pg_temp.igual((select checklist_revisado from ajustes where organizacion_id = xg), date '2026-11-20', 'admin_org guarda la fecha');
end;
$sec$;

-- @@ Contrato y acta: solo admin_org hasta prender el interruptor de Ajustes (0101)
do $sec$
declare
  xg uuid := pg_temp.xg();
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select string_agg(clave || ':' || activa, ',' order by clave) from herramientas
                          where organizacion_id = xg and clave in ('contrato_arrendamiento', 'acta_entrega')),
    'acta_entrega:true,contrato_arrendamiento:true', 'XG: contrato y acta encendidos en el catálogo');
  perform pg_temp.igual((select contratos_equipo from ajustes where organizacion_id = xg), false, 'El interruptor nace apagado');
  perform pg_temp.como('xchel@arqosuv.com');
  perform pg_temp.igual((select string_agg(clave, ',' order by orden) from mis_herramientas() where clave in ('contrato_arrendamiento', 'acta_entrega')),
    'contrato_arrendamiento,acta_entrega', 'admin_org ve contrato y acta');
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual(exists (select 1 from mis_herramientas() where clave in ('contrato_arrendamiento', 'acta_entrega')), false,
    'Con el interruptor apagado, el comisionista no los ve aunque el catálogo los tenga para su rol');
  perform registrar_uso_herramienta('contrato_arrendamiento', 'acceso');
  perform pg_temp.como('gaby@tasa.test');
  perform pg_temp.igual(exists (select 1 from mis_herramientas() where clave = 'contrato_arrendamiento'), false, 'Finanzas tampoco');
  perform pg_temp.debe_fallar($q$select guardar_contratos_equipo(true)$q$, 'Solo admin_org', 'Finanzas no prende el interruptor');
  perform pg_temp.como('xchel@arqosuv.com');
  perform guardar_contratos_equipo(true);
  perform pg_temp.como('xchel+ana@arqosuv.com');
  perform pg_temp.igual((select count(*) from mis_herramientas() where clave in ('contrato_arrendamiento', 'acta_entrega')), 2::bigint,
    'Con el interruptor prendido, el catálogo decide (el comisionista los ve)');
  perform pg_temp.como('xchel@arqosuv.com');
  perform guardar_contratos_equipo(false);
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from eventos_uso where herramienta = 'contrato_arrendamiento'
                          and persona_id = (select id from personas where correo = 'xchel+ana@arqosuv.com')), 0::bigint,
    'Sin la herramienta, el comisionista no registra uso del contrato');
end;
$sec$;

-- @@ Servicio de revisión de valor para el botón del checklist (0102)
do $sec$
begin
  perform pg_temp.sistema();
  perform pg_temp.igual((select count(*) from servicios where organizacion_id = pg_temp.xg() and activo
                          and nombre_notion = 'Avalúo Hacendario con Revisión de Valor'), 1::bigint, 'XG: el servicio de revisión de valor con su nombre en Notion');
  perform pg_temp.igual((select nombre from servicios where organizacion_id = pg_temp.xg()
                          and nombre_notion = 'Avalúo Hacendario con Revisión de Valor'), 'Revisión de valor', 'Nombre visible corto (0103); el de Notion no cambia');
end;
$sec$;

-- @@ Fin
do $$ begin raise notice 'Verificaciones correctas.'; end $$;

rollback;
