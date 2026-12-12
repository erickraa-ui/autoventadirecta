-- Contador de uso del asistente de IA (límite diario por IP y global).
create table public.asistente_uso (
  clave text not null,
  dia date not null default (now() at time zone 'America/Mexico_City')::date,
  n int not null default 0,
  primary key (clave, dia)
);
alter table public.asistente_uso enable row level security; -- sin políticas: solo service_role

create or replace function public.asistente_contar(clave text)
returns json language plpgsql security definer set search_path = '' as $$
declare hoy date := (now() at time zone 'America/Mexico_City')::date; mio int; tot int;
begin
  insert into public.asistente_uso as u (clave, dia, n) values (asistente_contar.clave, hoy, 1)
    on conflict (clave, dia) do update set n = u.n + 1 returning n into mio;
  insert into public.asistente_uso as u (clave, dia, n) values ('*total*', hoy, 1)
    on conflict (clave, dia) do update set n = u.n + 1 returning n into tot;
  delete from public.asistente_uso where dia < hoy - 30;
  return json_build_object('ip', mio, 'total', tot);
end $$;
revoke execute on function public.asistente_contar(text) from public, anon, authenticated;
grant execute on function public.asistente_contar(text) to service_role;
