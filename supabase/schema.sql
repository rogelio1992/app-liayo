-- LIAYO: esquema para Supabase, con roles.
-- Pégalo completo en Supabase → SQL Editor → New query → Run.
-- Se puede ejecutar más de una vez, y también sobre la versión anterior del esquema.
--
-- Roles:
--   admin     → hace todo: productos, precios de compra, todas las ventas, aprobar vendedores.
--               Puede haber varios. La primera cuenta creada queda como admin y
--               un admin puede hacer admin a otra cuenta desde Equipo.
--   vendedor  → ve el catálogo (sin precio de compra) y registra ventas; ve solo las ventas de hoy.
--   pendiente → cuenta nueva sin acceso hasta que el admin la apruebe como vendedor.

-- Perfiles y roles ------------------------------------------------------------
create table if not exists public.profiles (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  email      text,
  role       text not null default 'pendiente' check (role in ('admin','vendedor','pendiente')),
  created_at timestamptz not null default now()
);
alter table public.profiles add column if not exists name text;
-- Antes solo se permitía un admin; ahora puede haber varios.
drop index if exists public.profiles_un_solo_admin;

create or replace function public.my_role()
returns text language sql stable security definer set search_path = public as $$
  select role from public.profiles where user_id = auth.uid()
$$;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles(user_id, email, role)
  values (new.id, new.email,
          case when exists (select 1 from public.profiles where role = 'admin') then 'pendiente' else 'admin' end)
  on conflict (user_id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Cuentas que ya existían antes de este script: la más antigua queda como admin.
insert into public.profiles(user_id, email, role, created_at)
select u.id, u.email, 'pendiente', u.created_at from auth.users u
on conflict (user_id) do nothing;
update public.profiles set role = 'admin'
 where user_id = (select user_id from public.profiles order by created_at limit 1)
   and not exists (select 1 from public.profiles where role = 'admin');

alter table public.profiles enable row level security;
drop policy if exists "perfil: ver" on public.profiles;
create policy "perfil: ver" on public.profiles for select to authenticated
  using (user_id = auth.uid() or public.my_role() = 'admin');

create or replace function public.set_role(p_user uuid, p_role text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede cambiar roles';
  end if;
  if p_role not in ('admin','vendedor','pendiente') then
    raise exception 'Rol no válido';
  end if;
  if p_user = auth.uid() then
    raise exception 'No puedes cambiar tu propio rol';
  end if;
  update public.profiles set role = p_role where user_id = p_user;
end;
$$;

-- Nombre para reconocer a cada persona (lo pone el administrador).
-- También actualiza el nombre en sus ventas ya registradas.
create or replace function public.set_name(p_user uuid, p_name text)
returns void language plpgsql security definer set search_path = public as $$
declare v text := nullif(btrim(p_name), '');
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede cambiar nombres';
  end if;
  update public.profiles set name = v where user_id = p_user;
  update public.sales s set seller_name = coalesce(v, p.email)
    from public.profiles p where p.user_id = p_user and s.seller = p_user;
end;
$$;

-- Eliminar una cuenta (solo admin). Sus ventas quedan en el historial con su nombre.
create or replace function public.delete_user(p_user uuid)
returns void language plpgsql security definer set search_path = public, auth as $$
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede eliminar usuarios';
  end if;
  if p_user = auth.uid() then
    raise exception 'No puedes eliminar tu propia cuenta';
  end if;
  delete from auth.users where id = p_user;
end;
$$;

-- Productos ---------------------------------------------------------------------
create table if not exists public.products (
  id          text primary key,
  name        text not null,
  unit        text not null default 'u' check (unit in ('lb','kg','u','L','paq')),
  stock       numeric not null default 0,
  price       numeric not null default 0,
  cost        numeric,
  min_stock   numeric,
  img_url     text,
  deleted     boolean not null default false,
  updated_at  timestamptz not null default now()
);
alter table public.products add column if not exists category text;  -- para la lista de precios de WhatsApp
alter table public.products add column if not exists emoji text;
-- La versión anterior separaba los datos por cuenta; ahora son de la tienda.
alter table public.products drop column if exists owner cascade;

-- Ventas (cada venta guarda sus productos y líneas de precio en items) -----------
create table if not exists public.sales (
  id          text primary key,
  ts          timestamptz not null,
  total       numeric not null,
  items       jsonb not null,
  seller      uuid references auth.users(id) on delete set null default auth.uid(),
  created_at  timestamptz not null default now()
);
alter table public.sales drop column if exists owner cascade;
alter table public.sales add column if not exists seller uuid references auth.users(id) on delete set null default auth.uid();
alter table public.sales add column if not exists seller_name text;
alter table public.sales add column if not exists tip numeric not null default 0;  -- propina, va completa a la ganancia
alter table public.sales add column if not exists transfer numeric not null default 0;  -- parte del cobro pagada por transferencia
create index if not exists sales_ts_idx on public.sales(ts);

-- Permisos: las tablas completas son solo del admin -------------------------------
alter table public.products enable row level security;
alter table public.sales    enable row level security;

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.products, public.sales to authenticated;
grant select on public.profiles to authenticated;
revoke all on public.products, public.sales, public.profiles from anon;

drop policy if exists "productos propios" on public.products;
drop policy if exists "ventas propias"    on public.sales;
drop policy if exists "admin: productos"  on public.products;
drop policy if exists "admin: ventas"     on public.sales;
create policy "admin: productos" on public.products for all to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');
create policy "admin: ventas" on public.sales for all to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');

-- Cuentas: reinversiones, retiros y ajustes (solo admin) ----------------------------
create table if not exists public.movements (
  id         text primary key,
  ts         timestamptz not null,
  type       text not null check (type in ('reinversion','retiro')),
  amount     numeric not null check (amount > 0),
  note       text,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
-- 'transferencia': pasar dinero de la ganancia neta al fondo para reinvertir.
alter table public.movements drop constraint if exists movements_type_check;
alter table public.movements add constraint movements_type_check check (type in ('reinversion','retiro','transferencia','banco_ganancia','banco_reinversion'));
create table if not exists public.settings (
  key        text primary key,
  value      jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.movements enable row level security;
alter table public.settings  enable row level security;
grant select, insert, update, delete on public.movements, public.settings to authenticated;
revoke all on public.movements, public.settings from anon;
drop policy if exists "admin: movimientos" on public.movements;
drop policy if exists "admin: ajustes"     on public.settings;
create policy "admin: movimientos" on public.movements for all to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');
create policy "admin: ajustes" on public.settings for all to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');

-- Lo que ve el vendedor ------------------------------------------------------------
-- Catálogo sin precio de compra.
create or replace view public.catalogo as
  select id, name, unit, stock, price, min_stock, img_url, updated_at, category, emoji
    from public.products
   where not deleted and public.my_role() in ('admin','vendedor');

-- Quita el precio de compra de las líneas de una venta.
create or replace function public.strip_cost(j jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_agg(
           jsonb_set(it, '{lines}',
             (select coalesce(jsonb_agg(l - 'cost'), '[]'::jsonb) from jsonb_array_elements(it->'lines') l))
         ), '[]'::jsonb)
    from jsonb_array_elements(j) it
$$;

-- Ventas de hoy (hora de Cuba), sin precio de compra.
create or replace view public.ventas_hoy as
  select id, ts, total, public.strip_cost(items) as items, seller, seller_name, tip, transfer
    from public.sales
   where ts >= (date_trunc('day', now() at time zone 'America/Havana') at time zone 'America/Havana')
     and public.my_role() in ('admin','vendedor');

grant select on public.catalogo, public.ventas_hoy to authenticated;
revoke all on public.catalogo, public.ventas_hoy from anon;

-- Registrar una venta (admin o vendedor) -------------------------------------------
-- Descuenta stock en el mismo paso y toma el precio de compra desde la tabla, no del teléfono.
-- Si la misma venta llega dos veces (reintento sin conexión), no descuenta de nuevo.
drop function if exists public.register_sale(text, timestamptz, numeric, jsonb);
drop function if exists public.register_sale(text, timestamptz, numeric, jsonb, numeric);
drop function if exists public.register_sale(text, timestamptz, numeric, jsonb, numeric, numeric);
create function public.register_sale(p_id text, p_ts timestamptz, p_total numeric, p_items jsonb, p_tip numeric default 0, p_transfer numeric default 0)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  it    jsonb;
  l     jsonb;
  c     numeric;
  q     numeric;
  lines jsonb;
  v_items jsonb := '[]'::jsonb;
  tot   numeric := 0;
begin
  if coalesce(public.my_role(), '') not in ('admin','vendedor') then
    raise exception 'Tu cuenta no tiene permiso para registrar ventas';
  end if;

  insert into public.sales(id, ts, total, items, seller, seller_name, tip)
  values (p_id, p_ts, p_total, p_items, auth.uid(),
          (select coalesce(name, email) from public.profiles where user_id = auth.uid()),
          greatest(round(coalesce(p_tip, 0)), 0))
  on conflict (id) do nothing;
  if not found then
    return;
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    select cost into c from public.products where id = it->>'pid';
    lines := '[]'::jsonb;
    q := 0;
    for l in select * from jsonb_array_elements(it->'lines') loop
      lines := lines || jsonb_build_array(jsonb_set(l, '{cost}', coalesce(to_jsonb(c), 'null'::jsonb)));
      q   := q + (l->>'qty')::numeric;
      tot := tot + (l->>'qty')::numeric * (l->>'price')::numeric;
    end loop;
    v_items := v_items || jsonb_build_array(jsonb_set(it, '{lines}', lines));
    update public.products set stock = stock - q, updated_at = now() where id = it->>'pid';
  end loop;

  update public.sales set items = v_items, total = round(tot) + tip where id = p_id;
  update public.sales set transfer = least(greatest(round(coalesce(p_transfer, 0)), 0), total) where id = p_id;
end;
$$;

revoke execute on function public.register_sale(text, timestamptz, numeric, jsonb, numeric, numeric) from public, anon;
revoke execute on function public.set_role(uuid, text) from public, anon;
revoke execute on function public.set_name(uuid, text) from public, anon;
grant execute on function public.set_name(uuid, text) to authenticated;
revoke execute on function public.delete_user(uuid) from public, anon;
grant execute on function public.delete_user(uuid) to authenticated;
grant execute on function public.register_sale(text, timestamptz, numeric, jsonb, numeric, numeric) to authenticated;
grant execute on function public.set_role(uuid, text) to authenticated;
grant execute on function public.my_role() to authenticated;

-- Editar o eliminar una venta (solo admin) -------------------------------------------
-- update_sale devuelve al stock lo de la venta anterior y descuenta lo nuevo.
-- Mantiene el precio de compra que trae cada línea (o el actual del producto si no trae).
drop function if exists public.update_sale(text, jsonb);
drop function if exists public.update_sale(text, jsonb, numeric);
create or replace function public.update_sale(p_id text, p_items jsonb, p_tip numeric default null, p_transfer numeric default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  old_items jsonb;
  it jsonb;
  l  jsonb;
  c  numeric;
  lines jsonb;
  v_items jsonb := '[]'::jsonb;
  tot numeric := 0;
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede editar ventas';
  end if;
  select items into old_items from public.sales where id = p_id for update;
  if not found then
    return;
  end if;

  for it in select * from jsonb_array_elements(old_items) loop
    update public.products
       set stock = stock + (select coalesce(sum((x->>'qty')::numeric), 0) from jsonb_array_elements(it->'lines') x),
           updated_at = now()
     where id = it->>'pid';
  end loop;

  for it in select * from jsonb_array_elements(p_items) loop
    lines := '[]'::jsonb;
    for l in select * from jsonb_array_elements(it->'lines') loop
      c := coalesce((l->>'cost')::numeric, (select cost from public.products where id = it->>'pid'));
      lines := lines || jsonb_build_array(jsonb_set(l, '{cost}', coalesce(to_jsonb(c), 'null'::jsonb)));
      tot := tot + (l->>'qty')::numeric * (l->>'price')::numeric;
    end loop;
    if jsonb_array_length(lines) > 0 then
      v_items := v_items || jsonb_build_array(jsonb_set(it, '{lines}', lines));
      update public.products
         set stock = stock - (select sum((x->>'qty')::numeric) from jsonb_array_elements(lines) x),
             updated_at = now()
       where id = it->>'pid';
    end if;
  end loop;

  update public.sales
     set tip = case when p_tip is null then tip else greatest(round(p_tip), 0) end,
         items = v_items
   where id = p_id;
  update public.sales set total = round(tot) + tip where id = p_id;
  update public.sales
     set transfer = least(case when p_transfer is null then transfer else greatest(round(p_transfer), 0) end, total)
   where id = p_id;
end;
$$;

-- delete_sale devuelve al stock lo vendido y borra la venta.
create or replace function public.delete_sale(p_id text)
returns void language plpgsql security definer set search_path = public as $$
declare
  old_items jsonb;
  it jsonb;
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede eliminar ventas';
  end if;
  select items into old_items from public.sales where id = p_id for update;
  if not found then
    return;
  end if;
  for it in select * from jsonb_array_elements(old_items) loop
    update public.products
       set stock = stock + (select coalesce(sum((x->>'qty')::numeric), 0) from jsonb_array_elements(it->'lines') x),
           updated_at = now()
     where id = it->>'pid';
  end loop;
  delete from public.sales where id = p_id;
end;
$$;

revoke execute on function public.update_sale(text, jsonb, numeric, numeric) from public, anon;
revoke execute on function public.delete_sale(text) from public, anon;
grant execute on function public.update_sale(text, jsonb, numeric, numeric) to authenticated;
grant execute on function public.delete_sale(text) to authenticated;

-- Reiniciar (solo admin) -------------------------------------------------------------
-- reset_sales: borra todas las ventas y los movimientos de Cuentas; los productos y su stock quedan como están.
-- reset_all: borra ventas y productos. Las fotos las borra la app desde Storage.
create or replace function public.reset_sales()
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede borrar las ventas';
  end if;
  delete from public.sales where true;
  delete from public.movements where true;
end;
$$;

create or replace function public.reset_all()
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'admin' then
    raise exception 'Solo el administrador puede borrar todos los datos';
  end if;
  delete from public.sales where true;
  delete from public.movements where true;
  delete from public.products where true;
end;
$$;

revoke execute on function public.reset_sales() from public, anon;
revoke execute on function public.reset_all() from public, anon;
grant execute on function public.reset_sales() to authenticated;
grant execute on function public.reset_all() to authenticated;

-- Fotos de productos -------------------------------------------------------------
-- Bucket público de lectura; solo el admin sube o cambia fotos.
insert into storage.buckets (id, name, public)
values ('fotos', 'fotos', true)
on conflict (id) do nothing;

drop policy if exists "fotos: ver propias"     on storage.objects;
drop policy if exists "fotos: subir propias"   on storage.objects;
drop policy if exists "fotos: cambiar propias" on storage.objects;
drop policy if exists "fotos: borrar propias"  on storage.objects;
drop policy if exists "fotos: admin"           on storage.objects;

create policy "fotos: admin" on storage.objects for all to authenticated
  using (bucket_id = 'fotos' and public.my_role() = 'admin')
  with check (bucket_id = 'fotos' and public.my_role() = 'admin');
