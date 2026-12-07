-- KN ๑๐๙ Ticket : วางทั้งไฟล์นี้ใน Supabase > SQL Editor แล้วกด Run ครั้งเดียว

-- ===== ตาราง =====
create table if not exists public.events (
  id text primary key,
  name text not null,
  tag text default '',
  start_at timestamptz,
  doors text default '',
  place text default '',
  price text default '',
  dress text default '',
  cap int default 0,
  status text default 'open' check (status in ('open','closed')),
  line text default '',
  rules text default '',
  notice text default '',
  created_at timestamptz default now()
);

create table if not exists public.registrations (
  event_id text references public.events(id) on delete cascade,
  sid text not null,
  name text not null,
  cls text default '',
  tel text default '',
  created_at timestamptz default now(),
  primary key (event_id, sid)
);

create table if not exists public.checkins (
  event_id text references public.events(id) on delete cascade,
  sid text not null,
  name text not null,
  cls text default '',
  status text check (status in ('in','out')),
  in_at timestamptz,
  out_at timestamptz,
  last_at timestamptz default now(),
  hist jsonb default '[]'::jsonb,
  primary key (event_id, sid)
);

-- งานตัวอย่าง (แก้ได้ในหน้า "จัดการ" ของเว็บ)
insert into public.events (id, name, tag, place, price, dress, line, rules)
values ('kn109', 'คอนเสิร์ต KN ๑๐๙',
  'ค่ำคืนแห่งดนตรีโดยคณะกรรมการสภานักเรียน โรงเรียนกัลยาณีศรีธรรมราช',
  'โรงเรียนกัลยาณีศรีธรรมราช', 'ฟรี (ต้องลงทะเบียน)', 'ชุดนักเรียน',
  E'17:00 ประตูเปิด · สแกนบัตรเข้างาน\n17:30 พิธีเปิด\n18:00 การแสดงจากชมรมดนตรีโรงเรียน\n21:00 ปิดงาน · สแกนบัตรออกงาน',
  E'ทุกคนต้องสแกน QR ทั้งตอนเข้าและตอนออกจากงาน\nบัตร 1 ใบ ใช้ได้ 1 คน ห้ามส่งต่อให้ผู้อื่น\nเตรียม QR ให้พร้อมก่อนถึงประตู')
on conflict (id) do nothing;

-- ===== สิทธิ์ (RLS) =====
-- ทุกคนดูรายละเอียดงานได้ / เฉพาะสภา (ผู้ที่ล็อกอิน) แก้ไขได้
alter table public.events enable row level security;
alter table public.registrations enable row level security;
alter table public.checkins enable row level security;

drop policy if exists "events_read" on public.events;
create policy "events_read" on public.events for select using (true);
drop policy if exists "events_staff" on public.events;
create policy "events_staff" on public.events for all to authenticated using (true) with check (true);

-- รายชื่อลงทะเบียน: นักเรียนลงทะเบียนผ่านฟังก์ชัน register เท่านั้น / สภาดูได้
drop policy if exists "reg_staff_read" on public.registrations;
create policy "reg_staff_read" on public.registrations for select to authenticated using (true);
drop policy if exists "reg_staff_delete" on public.registrations;
create policy "reg_staff_delete" on public.registrations for delete to authenticated using (true);

-- การสแกน: เฉพาะสภา
drop policy if exists "chk_staff" on public.checkins;
create policy "chk_staff" on public.checkins for all to authenticated using (true) with check (true);

-- ===== ฟังก์ชัน =====
-- นักเรียนลงทะเบียน (เรียกได้โดยไม่ต้องล็อกอิน)
create or replace function public.register(p_event text, p_sid text, p_name text, p_cls text, p_tel text default '')
returns text language plpgsql security definer set search_path = public as $$
declare
  e public.events%rowtype;
  s text := left(regexp_replace(coalesce(p_sid,''), '[^A-Za-z0-9-]', '', 'g'), 40);
begin
  select * into e from public.events where id = p_event;
  if not found then return 'no_event'; end if;
  if e.status <> 'open' then return 'closed'; end if;
  if length(s) < 1 or length(trim(coalesce(p_name,''))) < 1 then return 'invalid'; end if;
  insert into public.registrations (event_id, sid, name, cls, tel)
  values (p_event, s, left(trim(p_name), 80), left(trim(coalesce(p_cls,'')), 20), left(trim(coalesce(p_tel,'')), 20))
  on conflict (event_id, sid) do update set name = excluded.name, cls = excluded.cls, tel = excluded.tel;
  return 'ok';
end $$;
revoke all on function public.register(text,text,text,text,text) from public;
grant execute on function public.register(text,text,text,text,text) to anon, authenticated;

-- สภาสแกนเข้า/ออก (ต้องล็อกอิน)
create or replace function public.scan(p_event text, p_sid text, p_name text default '', p_cls text default '', p_mode text default 'auto')
returns json language plpgsql security invoker set search_path = public as $$
declare
  e public.events%rowtype;
  c public.checkins%rowtype;
  r public.registrations%rowtype;
  s text := left(regexp_replace(coalesce(p_sid,''), '[^A-Za-z0-9-]', '', 'g'), 40);
  act text; nm text; cl text; n int; t timestamptz := now();
begin
  select * into e from public.events where id = p_event;
  if not found then return json_build_object('result','no_event'); end if;
  select * into c from public.checkins where event_id = p_event and sid = s for update;
  select * into r from public.registrations where event_id = p_event and sid = s;
  nm := coalesce(nullif(c.name,''), nullif(trim(p_name),''), r.name);
  cl := coalesce(nullif(c.cls,''), nullif(trim(p_cls),''), r.cls, '');
  if nm is null then return json_build_object('result','not_found','sid',s); end if;
  act := case when p_mode in ('in','out') then p_mode when c.status = 'in' then 'out' else 'in' end;
  if c.status = act then
    return json_build_object('result','already_'||act,'name',nm,'cls',cl,'at',case when act='in' then c.in_at else c.out_at end);
  end if;
  if act = 'in' and e.cap > 0 then
    select count(*) into n from public.checkins where event_id = p_event and status = 'in';
    if n >= e.cap then return json_build_object('result','full','name',nm,'cls',cl,'cap',e.cap); end if;
  end if;
  insert into public.checkins (event_id, sid, name, cls, status, in_at, out_at, last_at, hist)
  values (p_event, s, nm, cl, act, case when act='in' then t end, case when act='out' then t end, t,
          jsonb_build_array(jsonb_build_object('t',act,'at',t)))
  on conflict (event_id, sid) do update set
    status = act,
    in_at  = case when act='in'  then t else public.checkins.in_at end,
    out_at = case when act='out' then t else public.checkins.out_at end,
    last_at = t,
    hist = public.checkins.hist || jsonb_build_array(jsonb_build_object('t',act,'at',t));
  return json_build_object('result',act,'name',nm,'cls',cl,'at',t);
end $$;
revoke all on function public.scan(text,text,text,text,text) from public, anon;
grant execute on function public.scan(text,text,text,text,text) to authenticated;

-- ตัวเลขสรุป (ต้องล็อกอิน)
create or replace function public.event_stats(p_event text)
returns json language sql security invoker set search_path = public as $$
  select json_build_object(
    'reg',  (select count(*) from (select sid from public.registrations where event_id = p_event
                                   union select sid from public.checkins where event_id = p_event) u),
    'ent',  (select count(*) from public.checkins where event_id = p_event),
    'inn',  (select count(*) from public.checkins where event_id = p_event and status = 'in'),
    'out',  (select count(*) from public.checkins where event_id = p_event and status = 'out'),
    'wait', (select count(*) from public.registrations r where r.event_id = p_event
               and not exists (select 1 from public.checkins c where c.event_id = r.event_id and c.sid = r.sid))
  );
$$;
revoke all on function public.event_stats(text) from public, anon;
grant execute on function public.event_stats(text) to authenticated;

-- ===== อัปเดตสด (Realtime) =====
do $$ begin
  begin alter publication supabase_realtime add table public.events; exception when others then null; end;
  begin alter publication supabase_realtime add table public.registrations; exception when others then null; end;
  begin alter publication supabase_realtime add table public.checkins; exception when others then null; end;
end $$;
