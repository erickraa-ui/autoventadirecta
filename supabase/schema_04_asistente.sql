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

-- Tope de gasto mensual del asistente (la función lo consulta y suma el costo de cada respuesta).
create table public.asistente_gasto (mes text primary key, usd numeric(10,4) not null default 0, mensajes int not null default 0);
alter table public.asistente_gasto enable row level security;
create or replace function public.asistente_gasto_mes() returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select usd from public.asistente_gasto where mes = to_char(now() at time zone 'America/Mexico_City', 'YYYY-MM')), 0); $$;
create or replace function public.asistente_sumar_gasto(costo numeric) returns numeric language plpgsql security definer set search_path = '' as $$
declare total numeric; begin
  insert into public.asistente_gasto as g (mes, usd, mensajes) values (to_char(now() at time zone 'America/Mexico_City', 'YYYY-MM'), greatest(costo, 0), 1)
    on conflict (mes) do update set usd = g.usd + greatest(costo, 0), mensajes = g.mensajes + 1 returning usd into total;
  return total; end $$;
revoke execute on function public.asistente_gasto_mes(), public.asistente_sumar_gasto(numeric) from public, anon, authenticated;
grant execute on function public.asistente_gasto_mes(), public.asistente_sumar_gasto(numeric) to service_role;
