-- Promoção "paga N, ganha M grátis" (ex.: Black Friday — paga 5, ganha 1).
-- Configurada por evento. As ofertas são calculadas SEMPRE na base de dados.

alter table public.events
  add column promo_buy integer check (promo_buy is null or promo_buy between 1 and 50),
  add column promo_free integer not null default 1 check (promo_free between 1 and 10),
  add column promo_label text check (promo_label is null or char_length(promo_label) <= 60),
  add column promo_ends_at timestamptz;

comment on column public.events.promo_buy is 'Promoção activa se não for null: a cada promo_buy bilhetes pagos (do mesmo tipo) oferece promo_free.';

-- order_items.quantity passa a ser o total de bilhetes emitidos (pagos + oferta).
alter table public.order_items
  add column free_quantity integer not null default 0 check (free_quantity >= 0);
alter table public.order_items drop constraint if exists order_items_quantity_check;
alter table public.order_items drop constraint if exists order_items_check;
alter table public.order_items
  add constraint order_items_quantity_check check (quantity between 1 and 100 and free_quantity < quantity),
  add constraint order_items_check check (line_total_cents = unit_price_cents * (quantity - free_quantity));

create or replace function public.create_order(
  p_event_id uuid,
  p_items jsonb,
  p_customer_name text,
  p_customer_whatsapp text,
  p_customer_email text,
  p_payment_method public.payment_method,
  p_access_token_hash text,
  p_idempotency_key uuid,
  p_ttl_minutes integer,
  p_ip_hash text default null
)
returns table (order_id uuid, order_code text, total_cents bigint, created boolean)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_existing public.orders%rowtype;
  v_event public.events%rowtype;
  v_item record;
  v_tt public.ticket_types%rowtype;
  v_total bigint := 0;
  v_total_qty integer := 0;
  v_total_free integer := 0;
  v_free integer;
  v_promo boolean;
  v_year integer;
  v_seq integer;
  v_code text;
  v_order_id uuid;
  v_today date := (now() at time zone 'Africa/Maputo')::date;
  v_sort integer := 0;
begin
  select * into v_existing from public.orders o where o.idempotency_key = p_idempotency_key;
  if found then
    if v_existing.access_token_hash <> p_access_token_hash then
      raise exception 'IDEMPOTENCY_CONFLICT';
    end if;
    return query select v_existing.id, v_existing.code, v_existing.total_cents, false;
    return;
  end if;

  if p_ttl_minutes is null or p_ttl_minutes < 15 or p_ttl_minutes > 10080 then
    raise exception 'INVALID_TTL';
  end if;

  perform public.expire_stale_orders();

  select * into v_event from public.events e where e.id = p_event_id for share;
  if not found then
    raise exception 'EVENT_NOT_FOUND';
  end if;
  if v_event.status <> 'published' or v_event.sales_status <> 'open'
     or v_event.is_archived or v_event.event_date < v_today then
    raise exception 'EVENT_NOT_ON_SALE';
  end if;

  v_promo := v_event.promo_buy is not null
             and (v_event.promo_ends_at is null or now() < v_event.promo_ends_at);

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'EMPTY_ORDER';
  end if;

  if (select count(*) from jsonb_array_elements(p_items))
     <> (select count(distinct (e->>'ticket_type_id')) from jsonb_array_elements(p_items) e) then
    raise exception 'DUPLICATE_ITEM';
  end if;

  create temporary table if not exists _order_lines (
    ticket_type_id uuid, name text, category text, unit_price bigint, quantity integer, free_quantity integer, sort_order integer
  ) on commit drop;
  truncate _order_lines;

  for v_item in
    select (e->>'ticket_type_id')::uuid as ticket_type_id, (e->>'quantity')::integer as quantity
    from jsonb_array_elements(p_items) e
    order by (e->>'ticket_type_id')::uuid
  loop
    -- quantity = bilhetes PAGOS pedidos pelo cliente.
    if v_item.quantity is null or v_item.quantity < 1 then
      raise exception 'INVALID_QUANTITY';
    end if;

    select * into v_tt from public.ticket_types t
      where t.id = v_item.ticket_type_id and t.event_id = p_event_id and t.is_active
      for update;
    if not found then
      raise exception 'TICKET_TYPE_NOT_FOUND';
    end if;
    if v_item.quantity > v_tt.max_per_order then
      raise exception 'MAX_PER_TYPE_EXCEEDED';
    end if;

    v_free := case when v_promo then (v_item.quantity / v_event.promo_buy) * v_event.promo_free else 0 end;

    if v_item.quantity > (v_tt.quantity_total - v_tt.quantity_reserved - v_tt.quantity_sold) then
      raise exception 'SOLD_OUT';
    end if;
    -- Se não houver lugares para a oferta completa, oferece apenas o que existir.
    v_free := least(v_free, v_tt.quantity_total - v_tt.quantity_reserved - v_tt.quantity_sold - v_item.quantity);

    update public.ticket_types set quantity_reserved = quantity_reserved + v_item.quantity + v_free
      where id = v_tt.id;

    insert into _order_lines values
      (v_tt.id, v_tt.name, v_tt.category, v_tt.price_cents, v_item.quantity + v_free, v_free, v_tt.sort_order);
    v_total := v_total + v_tt.price_cents * v_item.quantity;
    v_total_qty := v_total_qty + v_item.quantity;
    v_total_free := v_total_free + v_free;
  end loop;

  -- O limite por encomenda conta só os bilhetes pagos.
  if v_total_qty > v_event.max_tickets_per_order then
    raise exception 'MAX_PER_ORDER_EXCEEDED';
  end if;

  v_year := extract(year from (now() at time zone 'Africa/Maputo'))::integer;
  insert into public.order_counters as c (year, last_value) values (v_year, 1)
    on conflict (year) do update set last_value = c.last_value + 1
    returning last_value into v_seq;
  v_code := format('HC-%s-%s', v_year, lpad(v_seq::text, 6, '0'));

  insert into public.orders (
    code, event_id, status, customer_name, customer_whatsapp, customer_email,
    payment_method, total_cents, access_token_hash, idempotency_key,
    terms_accepted_at, privacy_accepted_at, expires_at, ip_hash
  ) values (
    v_code, p_event_id, 'pending_payment', btrim(p_customer_name), p_customer_whatsapp,
    nullif(btrim(coalesce(p_customer_email, '')), ''), p_payment_method, v_total,
    p_access_token_hash, p_idempotency_key, now(), now(),
    now() + make_interval(mins => p_ttl_minutes), p_ip_hash
  ) returning id into v_order_id;

  for v_item in select * from _order_lines order by sort_order, name loop
    v_sort := v_sort + 1;
    insert into public.order_items (
      order_id, ticket_type_id, ticket_type_name, category, unit_price_cents,
      quantity, free_quantity, line_total_cents, sort_order
    ) values (
      v_order_id, v_item.ticket_type_id, v_item.name, v_item.category, v_item.unit_price,
      v_item.quantity, v_item.free_quantity, v_item.unit_price * (v_item.quantity - v_item.free_quantity), v_sort
    );
  end loop;

  insert into public.payment_audit_logs (order_id, action, metadata)
    values (v_order_id, 'order_created', jsonb_build_object(
      'total_cents', v_total, 'quantity', v_total_qty + v_total_free, 'free_quantity', v_total_free));

  return query select v_order_id, v_code, v_total, true;
end;
$$;

revoke execute on function public.create_order(uuid, jsonb, text, text, text, public.payment_method, text, uuid, integer, text) from public, anon, authenticated;
grant execute on function public.create_order(uuid, jsonb, text, text, text, public.payment_method, text, uuid, integer, text) to service_role;
