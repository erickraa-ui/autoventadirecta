-- Aprobación de vendedores, contacto por auto y lista de vendedores para administradores
alter table public.profiles
  add column estado text not null default 'pendiente' check (estado in ('pendiente','activo','suspendido')),
  add column email text not null default '';
-- el correo solo lo ve el administrador (vía admin_vendedores)
revoke select on public.profiles from anon, authenticated;
grant select (id, nombre, whatsapp, telefono, tipo, es_admin, estado, created_at) on public.profiles to anon, authenticated;

alter table public.vehicles
  add column contacto_nombre text not null default '',
  add column contacto_whatsapp text not null default '',
  add column contacto_telefono text not null default '';

-- el primer usuario registrado es el administrador general
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare primero boolean;
begin
  select not exists (select 1 from public.profiles where es_admin) into primero;
  insert into public.profiles (id, nombre, whatsapp, telefono, tipo, email, es_admin, estado)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'nombre',''),
    coalesce(new.raw_user_meta_data->>'whatsapp',''),
    coalesce(new.raw_user_meta_data->>'telefono',''),
    case when new.raw_user_meta_data->>'tipo' in ('particular','agencia') then new.raw_user_meta_data->>'tipo' else 'particular' end,
    coalesce(new.email,''),
    primero,
    case when primero then 'activo' else 'pendiente' end
  );
  return new;
end $$;

create or replace function public.profiles_before_update()
returns trigger language plpgsql set search_path = '' as $$
begin
  if not public.es_admin() then
    new.es_admin := old.es_admin; new.estado := old.estado; new.email := old.email;
    if new.tipo = 'lote' and old.tipo <> 'lote' then new.tipo := old.tipo; end if;
  end if;
  return new;
end $$;

create or replace function public.activo(uid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select estado = 'activo' from public.profiles where id = uid), false);
$$;

drop policy "ver anuncios" on public.vehicles;
create policy "ver anuncios" on public.vehicles for select
  using ((estado in ('publicado','vendido') and public.activo(owner_id))
         or owner_id = (select auth.uid()) or (select public.es_admin()));
drop policy "crear mis anuncios" on public.vehicles;
create policy "crear mis anuncios" on public.vehicles for insert to authenticated
  with check (owner_id = (select auth.uid()) and (public.activo((select auth.uid())) or (select public.es_admin())));
drop policy "editar mis anuncios" on public.vehicles;
create policy "editar mis anuncios" on public.vehicles for update to authenticated
  using ((owner_id = (select auth.uid()) and public.activo((select auth.uid()))) or (select public.es_admin()))
  with check ((owner_id = (select auth.uid()) and public.activo((select auth.uid()))) or (select public.es_admin()));

create or replace function public.admin_vendedores()
returns table (id uuid, nombre text, email text, whatsapp text, telefono text, tipo text, estado text, es_admin boolean, created_at timestamptz, autos bigint, publicados bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.es_admin() then raise exception 'Solo administradores'; end if;
  return query
    select p.id, p.nombre, p.email, p.whatsapp, p.telefono, p.tipo, p.estado, p.es_admin, p.created_at,
      count(v.id), count(v.id) filter (where v.estado = 'publicado')
    from public.profiles p left join public.vehicles v on v.owner_id = p.id
    group by p.id order by (p.estado = 'pendiente') desc, p.created_at desc;
end $$;
revoke execute on function public.admin_vendedores() from anon, public;
grant execute on function public.admin_vendedores() to authenticated;
