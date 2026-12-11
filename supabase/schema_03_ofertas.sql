-- Ofertas: personas que quieren vender su auto al lote / a los vendedores.
create table public.solicitudes (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  nombre text not null check (char_length(nombre) between 2 and 80),
  whatsapp text not null check (whatsapp ~ '^[0-9]{10}$'),
  email text not null default '' check (char_length(email) <= 120),
  marca text not null check (char_length(marca) between 1 and 40),
  modelo text not null check (char_length(modelo) between 1 and 60),
  version text not null default '' check (char_length(version) <= 60),
  anio int not null check (anio between 1950 and 2100),
  kilometraje int not null check (kilometraje between 0 and 2000000),
  transmision text not null default '' check (char_length(transmision) <= 20),
  precio_esperado int check (precio_esperado is null or precio_esperado between 0 and 100000000),
  comentarios text not null default '' check (char_length(comentarios) <= 2000),
  fotos text[] not null default '{}' check (cardinality(fotos) <= 10),
  estado text not null default 'nueva' check (estado in ('nueva','tomada','comprado','descartada')),
  tomada_por uuid references public.profiles(id) on delete set null,
  tomada_at timestamptz,
  nota text not null default '' check (char_length(nota) <= 1000)
);
create index solicitudes_estado_idx on public.solicitudes (estado, created_at desc);
create index solicitudes_tomada_idx on public.solicitudes (tomada_por);

alter table public.solicitudes enable row level security;
-- Cualquiera puede enviar una oferta; nadie la lee directo (solo por las funciones de abajo).
create policy "enviar oferta" on public.solicitudes for insert to anon, authenticated
  with check (estado = 'nueva' and tomada_por is null and tomada_at is null and nota = ''
    and (select bool_and(f like 'ofertas/' || id::text || '/%') from unnest(fotos) f) is not false);
grant insert on public.solicitudes to anon, authenticated;

create or replace function public.puede_ver_ofertas()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select es_admin or estado = 'activo' from public.profiles where id = (select auth.uid())), false);
$$;

create or replace function public.ofertas_lista()
returns table (id uuid, created_at timestamptz, nombre text, whatsapp text, email text, marca text, modelo text, version text,
  anio int, kilometraje int, transmision text, precio_esperado int, comentarios text, fotos text[], estado text,
  tomada_por uuid, tomada_por_nombre text, tomada_at timestamptz, nota text, mia boolean)
language plpgsql stable security definer set search_path = '' as $$
declare me uuid := auth.uid(); adm boolean := public.es_admin();
begin
  if not public.puede_ver_ofertas() then raise exception 'Sin permiso para ver ofertas'; end if;
  return query
  select s.id, s.created_at,
    case when adm or s.tomada_por = me then s.nombre else split_part(s.nombre, ' ', 1) end,
    case when adm or s.tomada_por = me then s.whatsapp else '' end,
    case when adm or s.tomada_por = me then s.email else '' end,
    s.marca, s.modelo, s.version, s.anio, s.kilometraje, s.transmision, s.precio_esperado, s.comentarios, s.fotos, s.estado,
    s.tomada_por, p.nombre, s.tomada_at,
    case when adm or s.tomada_por = me then s.nota else '' end,
    coalesce(s.tomada_por = me, false)
  from public.solicitudes s left join public.profiles p on p.id = s.tomada_por
  where adm or s.estado = 'nueva' or s.tomada_por = me
  order by s.created_at desc
  limit 500;
end $$;

create or replace function public.oferta_tomar(sid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not public.puede_ver_ofertas() then raise exception 'Sin permiso'; end if;
  update public.solicitudes set estado = 'tomada', tomada_por = auth.uid(), tomada_at = now()
   where id = sid and estado = 'nueva';
  return found;
end $$;

create or replace function public.oferta_actualizar(sid uuid, nuevo_estado text, nueva_nota text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.puede_ver_ofertas() then raise exception 'Sin permiso'; end if;
  if nuevo_estado not in ('nueva','tomada','comprado','descartada') then raise exception 'Estado inválido'; end if;
  update public.solicitudes set
    estado = nuevo_estado,
    nota = left(coalesce(nueva_nota, ''), 1000),
    tomada_por = case when nuevo_estado = 'nueva' then null else tomada_por end,
    tomada_at = case when nuevo_estado = 'nueva' then null else tomada_at end
  where id = sid and (tomada_por = auth.uid() or public.es_admin());
  if not found then raise exception 'Esta oferta no es tuya'; end if;
end $$;

create or replace function public.oferta_borrar(sid uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador puede borrar ofertas'; end if;
  delete from public.solicitudes where id = sid;
end $$;

create or replace function public.ofertas_nuevas()
returns int language sql stable security definer set search_path = '' as $$
  select case when public.puede_ver_ofertas() then (select count(*)::int from public.solicitudes where estado = 'nueva') else 0 end;
$$;

revoke execute on function public.puede_ver_ofertas(), public.ofertas_lista(), public.oferta_tomar(uuid),
  public.oferta_actualizar(uuid, text, text), public.oferta_borrar(uuid), public.ofertas_nuevas() from public, anon;
grant execute on function public.puede_ver_ofertas(), public.ofertas_lista(), public.oferta_tomar(uuid),
  public.oferta_actualizar(uuid, text, text), public.oferta_borrar(uuid), public.ofertas_nuevas() to authenticated;

-- Fotos de ofertas: cualquiera puede subir dentro de ofertas/
create policy "subir fotos de ofertas" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'vehiculos' and (storage.foldername(name))[1] = 'ofertas');
