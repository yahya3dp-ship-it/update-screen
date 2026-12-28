-- متتبع تحديثات البرامج: روابط البرامج، الإصدار 2.3
-- يُشغَّل مرة واحدة في SQL Editor لمشروع المتتبع، بعد tracker_v2.1.sql.
-- يتيح إضافة روابط كل برنامج وتعديلها من «إعدادات البرنامج».
-- إعادة تشغيله لا تغيّر الروابط المحفوظة، ولا يمس التحديثات ولا مفتاح Claude.

begin;

do $do$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'programs' and column_name = 'links'
  ) then
    alter table public.programs add column links jsonb not null default '[]'
      check (jsonb_typeof(links) = 'array');

    -- الروابط المعروفة، وهي نفسها في links.js
    update public.programs p set links = known.links
    from (values
      ('team-distribution', '[
        {"label": "لوحة التوزيع اليومي", "url": "https://yahya3dp-ship-it.github.io/teams-mini-app/dashboard.html"},
        {"label": "تطبيق المشرف", "url": "https://yahya3dp-ship-it.github.io/teams-mini-app/"},
        {"label": "شاشة التوظيف", "url": "https://yahya3dp-ship-it.github.io/teams-mini-app/recruitment.html"},
        {"label": "نموذج الموظف الجديد", "url": "https://yahya3dp-ship-it.github.io/teams-mini-app/new-employee.html"}
      ]'::jsonb),
      ('szklpwipr3exyor0r0bq', '[{"label": "فتح البرنامج", "url": "https://yahya3dp-ship-it.github.io/PermitDate/"}]'),
      ('update-tracker', '[{"label": "فتح البرنامج", "url": "https://yahya3dp-ship-it.github.io/update-screen/"}]')
    ) as known (id, links)
    where p.id = known.id;
  end if;
end
$do$;

-- كما في الإصدار 2.1، مع قبول الروابط. الروابط غير المرسلة تبقى كما هي.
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
    insert into public.programs (id, name, links, created_at)
    values (
      coalesce(item ->> 'id', gen_random_uuid()::text),
      item ->> 'name',
      coalesce(item -> 'links', '[]'),
      coalesce((item ->> 'created_at')::timestamptz, now())
    )
    on conflict (id) do update set
      name = excluded.name,
      links = case when item ? 'links' then excluded.links else programs.links end;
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

commit;

notify pgrst, 'reload schema';
