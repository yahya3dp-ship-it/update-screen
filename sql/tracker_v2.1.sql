-- متتبع تحديثات البرامج: قاعدة البيانات، الإصدار 2.1
-- يُشغَّل مرة واحدة في SQL Editor، وإعادة تشغيله لا تحذف البيانات.
-- أول تشغيل يعرض مفتاح Claude مرة واحدة فقط. لا تحفظه في المستودع ولا ترسله في محادثة.
-- القراءة والتعديل لمن سجّل الدخول فقط. أوقف التسجيل العام للحسابات من إعدادات Authentication.

begin;

create table if not exists public.programs (
  id text primary key default gen_random_uuid()::text,
  name text not null check (char_length(btrim(name)) between 1 and 80),
  created_at timestamptz default now()
);

create table if not exists public.updates (
  id text primary key default gen_random_uuid()::text,
  program_id text not null references public.programs (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 160),
  details text not null default '' check (char_length(details) <= 6000),
  type text not null default 'feature' check (type in ('feature', 'improve', 'fix')),
  priority smallint not null default 2 check (priority between 1 and 3),
  status text not null default 'idea' check (status in ('idea', 'plan', 'doing', 'done')),
  version text not null default '' check (char_length(version) <= 30),
  created_at timestamptz default now(), -- فارغ إذا كان التاريخ غير معروف
  done_at timestamptz,
  updated_at timestamptz not null default now()
);

create index if not exists updates_program_id_idx on public.updates (program_id);

alter table public.programs enable row level security;
alter table public.updates enable row level security;

revoke all on public.programs, public.updates from anon, authenticated;
grant select, insert, update, delete on public.programs, public.updates to authenticated;

drop policy if exists "signed in users manage programs" on public.programs;
create policy "signed in users manage programs" on public.programs
  for all to authenticated using (true) with check (true);

drop policy if exists "signed in users manage updates" on public.updates;
create policy "signed in users manage updates" on public.updates
  for all to authenticated using (true) with check (true);

-- باب خاص بـ Claude: يقرأ التحديثات ويضيفها ويعدّلها بمفتاح، ولا يستطيع الحذف
-- ولا الوصول إلى أي جدول آخر. لا يُحفظ المفتاح نفسه هنا، بل بصمته فقط.
create schema if not exists tracker_private;
revoke all on schema tracker_private from public;

create table if not exists tracker_private.claude_key (
  id smallint primary key default 1 check (id = 1),
  key_hash text not null
);

create or replace function public.tracker_sync(changes jsonb default '{}')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  given text := current_setting('request.headers', true)::jsonb ->> 'x-tracker-key';
  item jsonb;
  old_row public.updates;
  new_row public.updates;
begin
  if given is null or not exists (
    select 1 from tracker_private.claude_key
    where key_hash = encode(sha256(convert_to(given, 'UTF8')), 'hex')
  ) then
    raise sqlstate 'PT403' using message = 'invalid tracker key';
  end if;

  for item in select * from jsonb_array_elements(coalesce(changes -> 'programs', '[]')) loop
    insert into public.programs (id, name, created_at)
    values (
      coalesce(item ->> 'id', gen_random_uuid()::text),
      item ->> 'name',
      coalesce((item ->> 'created_at')::timestamptz, now())
    )
    on conflict (id) do update set name = excluded.name;
  end loop;

  -- الحقول غير المرسلة تبقى كما هي في التحديث الموجود
  for item in select * from jsonb_array_elements(coalesce(changes -> 'updates', '[]')) loop
    select * into old_row from public.updates where id = item ->> 'id' for update;
    if found then
      new_row := jsonb_populate_record(old_row, item);
    else
      new_row := jsonb_populate_record(null::public.updates, jsonb_build_object(
        'id', gen_random_uuid(), 'details', '', 'type', 'feature', 'priority', 2,
        'status', 'idea', 'version', '', 'created_at', now()
      ) || item);
    end if;
    if new_row.status <> 'done' then
      new_row.done_at := null;
    elsif not item ? 'done_at' and old_row.status is distinct from 'done' then
      new_row.done_at := now();
    end if;
    if not item ? 'updated_at' then
      new_row.updated_at := now();
    end if;

    insert into public.updates values (new_row.*)
    on conflict (id) do update set
      program_id = excluded.program_id, title = excluded.title, details = excluded.details,
      type = excluded.type, priority = excluded.priority, status = excluded.status,
      version = excluded.version, created_at = excluded.created_at,
      done_at = excluded.done_at, updated_at = excluded.updated_at;
  end loop;

  return jsonb_build_object(
    'programs', (select coalesce(jsonb_agg(p order by p.created_at), '[]') from public.programs p),
    'updates', (select coalesce(jsonb_agg(u order by u.id), '[]') from public.updates u)
  );
end;
$$;

revoke all on function public.tracker_sync(jsonb) from public, authenticated;
grant execute on function public.tracker_sync(jsonb) to anon;

commit;

-- لاستبدال المفتاح: شغّل delete from tracker_private.claude_key; ثم شغّل ما يلي مرة أخرى.
with fresh as materialized (
  select replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '') as key
), saved as (
  insert into tracker_private.claude_key (key_hash)
  select encode(sha256(convert_to(key, 'UTF8')), 'hex') from fresh
  on conflict (id) do nothing
  returning id
)
select key as "مفتاح Claude، انسخه الآن" from fresh where exists (select 1 from saved);
