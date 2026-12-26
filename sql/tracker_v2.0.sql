-- متتبع تحديثات البرامج: قاعدة البيانات، الإصدار 2.0
-- يُشغَّل مرة واحدة في SQL Editor، وإعادة تشغيله لا تحذف البيانات.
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

commit;
