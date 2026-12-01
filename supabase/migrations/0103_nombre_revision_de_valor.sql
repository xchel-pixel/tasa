-- ============================================================
-- 0103 — NOMBRE VISIBLE "REVISIÓN DE VALOR" (XG)
--
-- "Avalúo hacendario con revisión de valor" se cortaba en la lista de
-- servicios de la solicitud en el celular. Solo cambia el nombre que se
-- ve; el nombre en Notion sigue igual, y con él se liga el botón del
-- checklist. Pedido por Xchel el 30-nov-2026.
-- ============================================================

update servicios
   set nombre = 'Revisión de valor'
 where nombre_notion = 'Avalúo Hacendario con Revisión de Valor'
   and nombre = 'Avalúo hacendario con revisión de valor'
   and organizacion_id = (select o.id from organizaciones o where o.nombre = 'XG');
