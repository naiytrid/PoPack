-- =====================================================================
-- Admin cancels an order WITH a reason (shown to the customer).
-- Run once in Supabase > SQL Editor (safe to run again).
-- =====================================================================

create or replace function public.admin_cancel_order(oid uuid, reason text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare o orders;
begin
  if not is_admin() then raise exception 'Hanya admin'; end if;
  if reason is null or btrim(reason) = '' then raise exception 'Alasan pembatalan wajib diisi'; end if;
  select * into o from orders where id = oid for update;
  if not found then raise exception 'Pesanan tidak ditemukan'; end if;
  if o.status not in ('pending', 'approved') then
    raise exception 'Hanya pesanan Submitted atau Ordered yang bisa dibatalkan admin';
  end if;

  update orders set cancel_reason = 'Admin: ' || btrim(reason) where id = oid;
  perform admin_set_order_status(oid, 'cancelled');
end $function$;

-- Notification: tell the customer the order was cancelled by the admin, with the reason.
create or replace function public.notify_order_status()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  code text := upper(left(new.id::text, 8));
  who text;
  why text := '';
  tot numeric;
begin
  if new.status is not distinct from old.status then
    return new;
  end if;

  if coalesce(btrim(new.cancel_reason), '') <> '' then
    why := ' Alasan: ' || btrim(new.cancel_reason);
  end if;

  select coalesce(nullif(btrim(full_name), ''), 'Pelanggan') into who from profiles where id = new.user_id;

  if new.status = 'cancel_requested' then
    insert into notifications (user_id, type, title, body, order_id)
    select id, 'cancel_request', 'Permintaan batal',
           coalesce(who, 'Pelanggan') || ' mengajukan pembatalan pesanan #' || code || '.' || why, new.id
    from profiles where role = 'admin';

  elsif old.status = 'cancel_requested' and new.status in ('approved', 'pending') then
    insert into notifications (user_id, type, title, body, order_id)
    values (new.user_id, 'cancel_rejected', 'Pembatalan ditolak',
            'Pengajuan batal pesanan #' || code || ' ditolak. Pesanan tetap berjalan.', new.id);

  elsif new.status = 'approved' then
    select coalesce(sum(qty * price), 0) + new.shipping_fee into tot from order_items where order_id = new.id;
    insert into notifications (user_id, type, title, body, order_id)
    values (new.user_id, 'approved', 'Pesanan disetujui',
            'Pesanan #' || code || ' disetujui. Total yang harus dibayar: Rp '
            || replace(to_char(tot, 'FM999,999,999,999'), ',', '.')
            || '. Silakan transfer dan unggah bukti pembayaran.', new.id);

  elsif new.status = 'processing' then
    insert into notifications (user_id, type, title, body, order_id)
    values (new.user_id, 'processing', 'Pesanan diproses',
            'Pembayaran pesanan #' || code || ' terverifikasi. Pesanan sedang diproses dan tidak bisa dibatalkan.', new.id);

  elsif new.status = 'completed' then
    insert into notifications (user_id, type, title, body, order_id)
    values (new.user_id, 'completed', 'Pesanan selesai',
            'Pesanan #' || code || ' telah selesai.', new.id);

  elsif new.status = 'rejected' then
    insert into notifications (user_id, type, title, body, order_id)
    values (new.user_id, 'rejected', 'Pesanan ditolak',
            'Pesanan #' || code || ' ditolak admin.', new.id);

  elsif new.status = 'cancelled' then
    insert into notifications (user_id, type, title, body, order_id)
    values (new.user_id, 'cancelled', 'Pesanan dibatalkan',
            case
              when coalesce(new.cancel_reason, '') like 'Admin: %'
                then 'Pesanan #' || code || ' dibatalkan oleh admin. Alasan: ' || substr(btrim(new.cancel_reason), 8)
              else 'Pesanan #' || code || ' telah dibatalkan.'
            end, new.id);
  end if;
  return new;
end $function$;

revoke all on function public.admin_cancel_order(uuid, text) from public, anon;
grant execute on function public.admin_cancel_order(uuid, text) to authenticated;
notify pgrst, 'reload schema';
