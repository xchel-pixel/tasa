-- ============================================================
-- 0101 — CONTRATO DE ARRENDAMIENTO Y ACTA DE ENTREGA (fase 3)
--
-- 1. Dos herramientas nuevas del catálogo: contrato_arrendamiento y
--    acta_entrega. Encendidas en XG y DEMO; en las demás organizaciones
--    nacen apagadas, como todo el catálogo.
-- 2. Mientras el abogado las revisa, solo las ve admin_org: aunque el
--    catálogo las tenga para otros roles, mis_herramientas() no se las
--    entrega a nadie más hasta que admin_org prenda el interruptor de
--    Ajustes (ajustes.contratos_equipo, apagado al crearse). Con el
--    interruptor prendido, el catálogo decide como siempre (rol y nivel).
-- 3. Nada nuevo se guarda del contrato ni del acta: lo que se captura vive
--    en el navegador de quien lo usa. El uso (abrir y PDF) ya lo registra
--    registrar_uso_herramienta() desde 0100.
-- ============================================================

create or replace function sembrar_herramientas_de_contrato(p_org uuid)
returns void language sql security definer set search_path = public as $$
  insert into herramientas (organizacion_id, clave, nombre, activa, roles, niveles, en_menu, orden)
  values (p_org, 'contrato_arrendamiento', 'Contrato de arrendamiento', false, array['admin_org', 'finanzas', 'equipo', 'comisionista'], null, false, 52),
         (p_org, 'acta_entrega', 'Acta de entrega-recepción', false, array['admin_org', 'finanzas', 'equipo', 'comisionista'], null, false, 53)
  on conflict (organizacion_id, clave) do nothing;
$$;
revoke all on function sembrar_herramientas_de_contrato(uuid) from public, anon, authenticated;
select sembrar_herramientas_de_contrato(id) from organizaciones;

create or replace function sembrar_herramientas_de_contrato_al_crear()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform sembrar_herramientas_de_contrato(new.id);
  return null;
end;
$$;
create trigger sembrar_herramientas_de_contrato_al_crear after insert on organizaciones
  for each row execute function sembrar_herramientas_de_contrato_al_crear();
revoke all on function sembrar_herramientas_de_contrato_al_crear() from public, anon, authenticated;

update herramientas set activa = true
 where clave in ('contrato_arrendamiento', 'acta_entrega')
   and organizacion_id in (select id from organizaciones where nombre = 'XG' or demo);

-- El interruptor: apagado. Solo admin_org lo cambia.
alter table ajustes add column contratos_equipo boolean not null default false;

create or replace function guardar_contratos_equipo(p_activa boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not soy_admin_org() then
    raise exception 'Solo admin_org';
  end if;
  perform set_config('tasa.motivo', case when coalesce(p_activa, false) then 'Contrato y acta abiertos al equipo' else 'Contrato y acta solo admin_org' end, true);
  update ajustes set contratos_equipo = coalesce(p_activa, false) where organizacion_id = mi_org();
  perform set_config('tasa.motivo', '', true);
end;
$$;
revoke all on function guardar_contratos_equipo(boolean) from public, anon, authenticated;
grant execute on function guardar_contratos_equipo(boolean) to authenticated;

-- mis_herramientas(): la de 0094, más el candado del contrato y el acta.
create or replace function mis_herramientas()
returns table (clave text, nombre text, en_menu boolean, orden integer)
language sql stable security definer set search_path = public as $$
  with yo as materialized (
    select mi_org() as org, mi_rol() as rol, mi_persona_id() as persona
  ), hs as materialized (
    select h.clave, h.nombre, h.en_menu, h.orden, h.niveles
      from herramientas h, yo
     where h.organizacion_id = yo.org and h.activa and yo.rol = any (h.roles)
       -- 0101: contrato y acta, solo admin_org mientras el interruptor de Ajustes esté apagado.
       and (h.clave not in ('contrato_arrendamiento', 'acta_entrega') or yo.rol = 'admin_org'
            or coalesce((select a.contratos_equipo from ajustes a where a.organizacion_id = yo.org), false))
  ), com as materialized (
    select
      (yo.rol = 'comisionista' and exists (select 1 from hs where hs.niveles is not null)) as con_niveles,
      (yo.rol = 'comisionista' and exists (select 1 from hs where herramienta_de_activos(hs.clave))) as con_activos
      from yo
  ), calc as materialized (
    select
      case when com.con_niveles then mi_nivel_actual() end as nivel,
      case when com.con_niveles then nivel_herramientas(yo.org, yo.persona, mes_de(hoy_mx())) end as nivel_h,
      case when com.con_niveles then herramientas_sin_limite(yo.org, yo.persona) else false end as sin_limite,
      case when com.con_activos then esta_inactiva(yo.org, yo.persona) else false end as inactiva
      from yo, com
  )
  select hs.clave, hs.nombre, hs.en_menu, hs.orden
    from hs, yo, calc
   where (yo.rol <> 'comisionista' or hs.niveles is null or calc.nivel = any (hs.niveles)
          or calc.nivel_h = any (hs.niveles) or coalesce(calc.sin_limite, false))
     and not (yo.rol = 'comisionista' and herramienta_de_activos(hs.clave) and coalesce(calc.inactiva, false))
   order by hs.orden;
$$;
revoke all on function mis_herramientas() from public, anon;
grant execute on function mis_herramientas() to authenticated;
