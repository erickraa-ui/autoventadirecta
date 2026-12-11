-- AutoVentaDirecta: esquema de base de datos (Supabase / Postgres)
-- Perfiles de anunciantes, vehículos y fotos con seguridad por fila (RLS).

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nombre text not null default '',
  whatsapp text not null default '',
  telefono text not null default '',
  tipo text not null default 'particular' check (tipo in ('particular','lote','agencia')),
  es_admin boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.vehicles (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  marca text not null,
  modelo text not null,
  version text not null default '',
  anio int not null check (anio between 1950 and 2100),
  precio numeric(12,0) not null check (precio >= 0),
  kilometraje int not null default 0 check (kilometraje >= 0),
  transmision text not null default 'Automática' check (transmision in ('Automática','Manual')),
  combustible text not null default 'Gasolina' check (combustible in ('Gasolina','Diésel','Híbrido','Eléctrico','Gas')),
  carroceria text not null default 'Sedán' check (carroceria in ('Sedán','Hatchback','SUV','Pickup','Van','Coupé','Convertible','Camión')),
  color text not null default '',
  puertas int,
  ubicacion text not null default '',
  descripcion text not null default '',
  fotos text[] not null default '{}',
  estado text not null default 'publicado' check (estado in ('publicado','pausado','vendido')),
  destacado boolean not null default false,
  vistas int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index vehicles_listado_idx on public.vehicles (estado, created_at desc);
create index vehicles_owner_idx on public.vehicles (owner_id);
create index vehicles_marca_idx on public.vehicles (marca);
create index vehicles_precio_idx on public.vehicles (precio);

-- Helper: ¿el usuario actual es administrador?
create or replace function public.es_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select es_admin from public.profiles where id = (select auth.uid())), false);
$$;

-- Perfil automático al registrarse
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, nombre, whatsapp, telefono, tipo)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'nombre',''),
    coalesce(new.raw_user_meta_data->>'whatsapp',''),
    coalesce(new.raw_user_meta_data->>'telefono',''),
    case when new.raw_user_meta_data->>'tipo' in ('particular','lote','agencia')
         then new.raw_user_meta_data->>'tipo' else 'particular' end
  );
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users for each row execute function public.handle_new_user();

-- updated_at automático, y evitar que un anunciante se marque como destacado/admin
create or replace function public.vehicles_before_write()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  if not public.es_admin() then
    if tg_op = 'INSERT' then
      new.destacado := false; new.vistas := 0;
    else
      new.destacado := old.destacado; new.vistas := old.vistas; new.owner_id := old.owner_id;
    end if;
  end if;
  return new;
end $$;

create trigger vehicles_before_write
  before insert or update on public.vehicles for each row execute function public.vehicles_before_write();

create or replace function public.profiles_before_update()
returns trigger language plpgsql set search_path = '' as $$
begin
  if not public.es_admin() then new.es_admin := old.es_admin; end if;
  return new;
end $$;

create trigger profiles_before_update
  before update on public.profiles for each row execute function public.profiles_before_update();

-- Contador de vistas (cualquiera puede sumar una vista a un anuncio publicado)
create or replace function public.sumar_vista(vid uuid)
returns void language sql security definer set search_path = '' as $$
  update public.vehicles set vistas = vistas + 1 where id = vid and estado = 'publicado';
$$;
grant execute on function public.sumar_vista(uuid) to anon, authenticated;

-- RLS
alter table public.profiles enable row level security;
alter table public.vehicles enable row level security;

-- Los datos de contacto del vendedor son públicos (los anunciantes los publican para vender)
create policy "perfiles visibles" on public.profiles for select using (true);
create policy "editar mi perfil" on public.profiles for update to authenticated
  using (id = (select auth.uid()) or (select public.es_admin()))
  with check (id = (select auth.uid()) or (select public.es_admin()));

create policy "ver anuncios" on public.vehicles for select
  using (estado in ('publicado','vendido') or owner_id = (select auth.uid()) or (select public.es_admin()));
create policy "crear mis anuncios" on public.vehicles for insert to authenticated
  with check (owner_id = (select auth.uid()));
create policy "editar mis anuncios" on public.vehicles for update to authenticated
  using (owner_id = (select auth.uid()) or (select public.es_admin()))
  with check (owner_id = (select auth.uid()) or (select public.es_admin()));
create policy "borrar mis anuncios" on public.vehicles for delete to authenticated
  using (owner_id = (select auth.uid()) or (select public.es_admin()));

-- Fotos: bucket público; cada anunciante solo escribe en su carpeta {uid}/...
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('vehiculos','vehiculos', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy "subir fotos propias" on storage.objects for insert to authenticated
  with check (bucket_id = 'vehiculos' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "editar fotos propias" on storage.objects for update to authenticated
  using (bucket_id = 'vehiculos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.es_admin())));
create policy "borrar fotos propias" on storage.objects for delete to authenticated
  using (bucket_id = 'vehiculos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.es_admin())));
