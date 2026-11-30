-- ============================================================
-- 0102 — SERVICIO "AVALÚO HACENDARIO CON REVISIÓN DE VALOR" (XG)
--
-- Para el botón "Solicitar a MGP" del consejo del checklist que sugiere
-- revisar el valor catastral. Su nombre en Notion es la opción de
-- "Tipo de Trámite" que ya existe. Textos aprobados por Xchel el
-- 30-nov-2026.
-- ============================================================

insert into servicios (organizacion_id, nombre, orden, activo, alcance, tiempo_entrega, documentos, nombre_notion)
select o.id, 'Avalúo hacendario con revisión de valor',
       (select coalesce(max(s.orden), 0) from servicios s where s.organizacion_id = o.id) + 1, true,
       'Avalúo hacendario del inmueble y solicitud a Catastro de revisión del valor catastral cuando está por encima del valor de mercado.',
       'Avalúo: 3 días hábiles a partir de la visita. La resolución depende de Catastro.',
       E'Escritura del inmueble.\nClave catastral y último recibo de predial.\nIdentificación del propietario.',
       'Avalúo Hacendario con Revisión de Valor'
  from organizaciones o
 where o.nombre = 'XG'
on conflict do nothing;
