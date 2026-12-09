-- Retofoto — migración 3: grupos cerrados de verdad
-- Pega esto entero en el SQL Editor de Supabase (el mismo proyecto de siempre) y dale a "Run".
-- No borra datos: solo cambia quién puede ver y hacer qué. Se puede ejecutar más de una vez.
--
-- Antes: cualquiera con cuenta podía ver todos los grupos (con su código) y meterse en
-- cualquiera. Ahora:
--   · Solo ves los grupos en los que estás (o que has creado).
--   · Para entrar en un grupo hace falta su código, que comprueba el servidor.
--   · Solo ves el nombre y el avatar de quien comparte grupo contigo.
--   · Las fotos solo se pueden subir a un grupo del que eres miembro, y cada envío
--     apunta a tu propia foto.

-- ============= FUNCIONES =============

create or replace function comparte_grupo(otro uuid)
returns boolean
language sql
security definer
set search_path = public
stable
as $$
  select exists(
    select 1 from miembros yo join miembros el on el.grupo_id = yo.grupo_id
    where yo.user_id = auth.uid() and el.user_id = otro
  );
$$;

-- Unirse con un código. Devuelve el grupo, o nada si el código no existe.
create or replace function unirme_con_codigo(c text)
returns table (id uuid, nombre text, codigo text, ya_miembro boolean)
language plpgsql
security definer
set search_path = public
as $$
declare
  g grupos%rowtype;
  insertadas int;
begin
  if auth.uid() is null then
    raise exception 'Hace falta iniciar sesión.';
  end if;
  select * into g from grupos where grupos.codigo = upper(trim(c));
  if not found then
    return;
  end if;
  insert into miembros (grupo_id, user_id) values (g.id, auth.uid())
  on conflict do nothing;
  get diagnostics insertadas = row_count;
  return query select g.id, g.nombre, g.codigo, insertadas = 0;
end;
$$;

revoke all on function unirme_con_codigo(text) from public, anon;
grant execute on function unirme_con_codigo(text) to authenticated;
revoke all on function comparte_grupo(uuid) from public, anon;
grant execute on function comparte_grupo(uuid) to authenticated;

-- ============= PERFILES =============

drop policy if exists "perfiles visibles a autenticados" on profiles;
drop policy if exists "ver perfiles de mis grupos" on profiles;
create policy "ver perfiles de mis grupos" on profiles for select using (
  id = auth.uid() or comparte_grupo(id)
);

-- ============= GRUPOS =============

drop policy if exists "grupos visibles a autenticados" on grupos;
drop policy if exists "ver mis grupos" on grupos;
create policy "ver mis grupos" on grupos for select using (
  creado_por = auth.uid() or soy_miembro(id)
);

-- ============= MIEMBROS =============
-- Directamente solo puedes añadirte a un grupo que has creado tú (al crearlo).
-- Para los demás grupos se usa unirme_con_codigo.

drop policy if exists "unirme a un grupo" on miembros;
drop policy if exists "entrar en mi grupo nuevo" on miembros;
create policy "entrar en mi grupo nuevo" on miembros for insert with check (
  user_id = auth.uid()
  and exists (select 1 from grupos g where g.id = grupo_id and g.creado_por = auth.uid())
);

-- ============= ENVÍOS =============

drop policy if exists "subir mi envio" on envios;
create policy "subir mi envio" on envios for insert with check (
  user_id = auth.uid()
  and soy_miembro(grupo_id)
  and foto_path = grupo_id::text || '/' || reto_id::text || '/' || auth.uid()::text || '/foto.jpg'
);

-- ============= FOTOS =============

drop policy if exists "subir mi foto" on storage.objects;
create policy "subir mi foto"
on storage.objects for insert
with check (
  bucket_id = 'fotos'
  and (storage.foldername(name))[3] = auth.uid()::text
  and soy_miembro(((storage.foldername(name))[1])::uuid)
);

-- Para poder repetir la subida si la primera vez falló a medias.
drop policy if exists "cambiar mi foto" on storage.objects;
create policy "cambiar mi foto"
on storage.objects for update
using (
  bucket_id = 'fotos'
  and (storage.foldername(name))[3] = auth.uid()::text
)
with check (
  bucket_id = 'fotos'
  and (storage.foldername(name))[3] = auth.uid()::text
  and soy_miembro(((storage.foldername(name))[1])::uuid)
);

-- ============= FIN =============
