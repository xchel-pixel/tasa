-- ============================================================
-- 0104 — DOMICILIO DE TRES TRABAJOS TRAÍDOS DE NOTION
--
-- En MGP-2026-0671, 0675 y 0680 la "Dirección" quedó con la descripción
-- completa del trabajo (servicio, superficies, indiviso). Aquí se deja
-- solo el domicilio y el municipio; la descripción no se toca, ni Notion.
-- Textos aprobados por Xchel el 30-nov-2026.
--
-- Solo cambia la fila si la dirección sigue siendo igual a la
-- descripción: si alguien ya la corrigió a mano, se respeta.
-- ============================================================

update solicitudes s
   set inmueble_direccion = v.direccion,
       inmueble_municipio = coalesce(s.inmueble_municipio, v.municipio)
  from (values
    ('MGP-2026-0671', 'Carretera Estatal 200, Galeras', 'Colón'),
    ('MGP-2026-0675', 'Prol. José María Truchuelo 1004-A int. 102, Condominio I, Punta del Este', 'Corregidora'),
    ('MGP-2026-0680', 'Paseo Constituyentes 1085 int. 2 (Edif. V), Cond. Constituyentes Las Delicias, Fracc. Las Delicias, El Pueblito', 'Corregidora')
  ) as v(folio, direccion, municipio)
 where s.folio = v.folio
   and s.inmueble_direccion = s.inmueble_descripcion;
