-- LIAYO: esquema para Supabase.
-- Pégalo completo en Supabase → SQL Editor → New query → Run.
-- Se puede ejecutar más de una vez sin romper nada.

-- Productos ---------------------------------------------------------------
create table if not exists public.products (
  id          text primary key,
  owner       uuid not null default auth.uid() references auth.users(id) on delete cascade,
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
create index if not exists products_owner_idx on public.products(owner);

-- Ventas (cada venta guarda sus productos y líneas de precio en items) ----
create table if not exists public.sales (
  id          text primary key,
  owner       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  ts          timestamptz not null,
  total       numeric not null,
  items       jsonb not null,
  created_at  timestamptz not null default now()
);
create index if not exists sales_owner_ts_idx on public.sales(owner, ts);

-- Seguridad: cada cuenta ve y cambia solo sus datos ------------------------
-- Permisos explícitos para la API (por si el proyecto no los da automáticamente).
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.products, public.sales to authenticated;
revoke all on public.products, public.sales from anon;

alter table public.products enable row level security;
alter table public.sales    enable row level security;

drop policy if exists "productos propios" on public.products;
create policy "productos propios" on public.products for all to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists "ventas propias" on public.sales;
create policy "ventas propias" on public.sales for all to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

-- Registrar una venta y descontar stock en un solo paso --------------------
-- Si la misma venta llega dos veces (reintento sin conexión), no descuenta de nuevo.
create or replace function public.register_sale(p_id text, p_ts timestamptz, p_total numeric, p_items jsonb)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  it jsonb;
  q  numeric;
begin
  insert into public.sales(id, ts, total, items)
  values (p_id, p_ts, p_total, p_items)
  on conflict (id) do nothing;
  if not found then
    return;
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    select coalesce(sum((l->>'qty')::numeric), 0) into q
      from jsonb_array_elements(it->'lines') l;
    update public.products
       set stock = stock - q, updated_at = now()
     where id = it->>'pid' and owner = auth.uid();
  end loop;
end;
$$;
grant execute on function public.register_sale(text, timestamptz, numeric, jsonb) to authenticated;

-- Fotos de productos --------------------------------------------------------
-- Bucket público de lectura; cada cuenta sube solo a su carpeta (su id de usuario).
insert into storage.buckets (id, name, public)
values ('fotos', 'fotos', true)
on conflict (id) do nothing;

drop policy if exists "fotos: ver propias"    on storage.objects;
drop policy if exists "fotos: subir propias"  on storage.objects;
drop policy if exists "fotos: cambiar propias" on storage.objects;
drop policy if exists "fotos: borrar propias" on storage.objects;

create policy "fotos: ver propias" on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "fotos: subir propias" on storage.objects for insert to authenticated
  with check (bucket_id = 'fotos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "fotos: cambiar propias" on storage.objects for update to authenticated
  using (bucket_id = 'fotos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "fotos: borrar propias" on storage.objects for delete to authenticated
  using (bucket_id = 'fotos' and (storage.foldername(name))[1] = auth.uid()::text);
