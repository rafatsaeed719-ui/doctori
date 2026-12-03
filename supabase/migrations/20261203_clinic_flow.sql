-- =====================================================================
-- دكتوري — تحديث العيادة: تسجيل الأسستنت، الطابور، الإعادة، الروشتة، الأدوية،
-- ملاحظات التشخيص، رسايل الأسستنت، الدخل الشهري.
-- Migration: 20261203_clinic_flow.sql
-- آمن للتشغيل أكتر من مرة (IF NOT EXISTS / OR REPLACE / DROP IF EXISTS).
--
-- بيتبني على الموجود بدل ما يكرره:
--   * الأسستنت     ⇐ public.doctor_assistants + public.acts_for()   (مفيش clinic_assistants)
--   * الأدمن        ⇐ public.is_admin() / profiles.role = 'admin'      (مفيش app_admins، ومش بنعيد تعريف is_admin)
--   * أسعار الكشف  ⇐ doctors.price_list ('visit' / 'revisit')          (مفيش clinic_settings)
--   * الإعادات      ⇐ public.followups  (عمود prescription_id جديد)     (مفيش جدول revisits)
--   * الروشتة       ⇐ public.prescriptions + items jsonb               (مفيش prescription_items)
--   * التحديث اللحظي ⇐ triggers الـ _sync_ping الموجودة (0019) بدل publication جديد
-- الجداول الجديدة فعلاً: drugs, visits, diagnosis_notes, staff_messages, subscription_payments
-- =====================================================================

-- ---------- الأنواع ----------
-- نفس قايمة أشكال الأدوية اللي في التطبيق (medForms) + الأربعة اللي في المواصفات
do $$ begin
  create type public.drug_form as enum
    ('tablet','capsule','syrup','injection','drops','cream','inhaler','sachet','suppository','other',
     'gel','eye_drops','chewable','patch');
exception when duplicate_object then null; end $$;
-- tablet=أقراص syrup=شراب injection=حقن cream=كريم gel=جل drops=نقط
-- eye_drops=قطرة chewable=مضغ patch=لصق

do $$ begin
  create type public.visit_kind as enum ('visit','revisit');           -- كشف / إعادة
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.visit_status as enum ('waiting','called','done','cancelled');
  -- waiting = متسجل برا | called = الدكتور علّم ✓ | done = خلص
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.message_kind as enum ('note','request');          -- ملحوظة / طلب يحتاج قبول أو رفض
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.message_status as enum ('unread','read','approved','rejected');
exception when duplicate_object then null; end $$;

-- ---------- ربط الموجود بالجديد ----------
-- الإعادة = متابعة مجدولة (followups). الروشتة اللي فيها يوم إعادة تحجز واحدة تلقائياً.
alter table public.followups
  add column if not exists prescription_id uuid references public.prescriptions(id) on delete cascade;
create index if not exists idx_followups_prescription on public.followups (prescription_id);

-- ---------- دالة الصلاحيات ----------
-- الدكتور نفسه، أو أسستنت عنده صلاحية الحجز، أو الأدمن
create or replace function public.is_clinic_member(p_doctor uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() or public.acts_for(p_doctor, 'bookings');
$$;

-- ---------- قايمة أدوية الدكتور ----------
create table if not exists public.drugs (
  id             uuid primary key default gen_random_uuid(),
  doctor_id      uuid not null references public.doctors(id) on delete cascade,
  name           text not null check (length(trim(name)) between 1 and 150),
  form           public.drug_form not null,
  default_dose   text check (default_dose is null or length(default_dose) <= 300),
  sold_in_strips boolean not null default false,
  default_strips int check (default_strips is null or default_strips between 0 and 1000),
  notes          text check (notes is null or length(notes) <= 500),
  created_at     timestamptz not null default now(),
  unique (doctor_id, name, form)
);
create index if not exists drugs_doctor_name_idx on public.drugs (doctor_id, lower(name));

-- ---------- قايمة مرضى العيادة للأسستنت والدكتور ----------
-- المرضى المرتبطين بالدكتور (للبحث والتسجيل). الأسستنت بيشوفها بصلاحية الحجز بدل صلاحية "المرضى".
create or replace function public.clinic_patients(p_doctor uuid default null)
returns table (patient_id uuid, patient_name text, phone text, avatar_url text, gender public.gender, age int)
language sql stable security definer set search_path = public as $$
  select p.id, p.full_name, p.phone, p.avatar_url, p.gender,
         case when p.birth_date is null then null else extract(year from age(p.birth_date))::int end
    from care_links l
    join profiles p on p.id = l.patient_id
   where l.doctor_id = coalesce(p_doctor, auth.uid())
     and l.status = 'active'
     and public.is_clinic_member(coalesce(p_doctor, auth.uid()))
   order by p.full_name;
$$;

-- ---------- الطابور (زيارات النهارده) ----------
create table if not exists public.visits (
  id            uuid primary key default gen_random_uuid(),
  doctor_id     uuid not null references public.doctors(id) on delete cascade,
  patient_id    uuid not null references public.patients(id) on delete cascade,
  registered_by uuid references public.profiles(id) on delete set null,   -- الأسستنت
  visit_date    date not null default (now() at time zone 'Africa/Cairo')::date,
  queue_no      int,
  kind          public.visit_kind not null default 'visit',
  fee           numeric(10,2) not null default 0,
  status        public.visit_status not null default 'waiting',
  called_at     timestamptz,
  done_at       timestamptz,
  revisit_id    uuid references public.followups(id) on delete set null,
  created_at    timestamptz not null default now()
);
create index if not exists visits_doctor_date_idx on public.visits (doctor_id, visit_date, queue_no);
create index if not exists visits_patient_idx     on public.visits (patient_id, visit_date desc);
create unique index if not exists visits_queue_unique on public.visits (doctor_id, visit_date, queue_no);

-- ---------- ملاحظات التشخيص ----------
create table if not exists public.diagnosis_notes (
  id                 uuid primary key default gen_random_uuid(),
  visit_id           uuid references public.visits(id) on delete cascade,
  doctor_id          uuid not null references public.doctors(id) on delete cascade,
  patient_id         uuid not null references public.patients(id) on delete cascade,
  body               text not null check (length(trim(body)) between 1 and 4000),
  visible_to_patient boolean not null default false,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index if not exists diagnosis_notes_patient_idx on public.diagnosis_notes (patient_id, created_at desc);

-- ---------- رسايل الأسستنت ↔ الدكتور ----------
create table if not exists public.staff_messages (
  id          uuid primary key default gen_random_uuid(),
  doctor_id   uuid not null references public.doctors(id) on delete cascade,
  sender_id   uuid not null references public.profiles(id) on delete cascade,
  parent_id   uuid references public.staff_messages(id) on delete cascade,   -- الرد
  kind        public.message_kind not null default 'note',
  body        text not null check (length(trim(body)) between 1 and 2000),
  status      public.message_status not null default 'unread',
  read_at     timestamptz,
  decided_at  timestamptz,
  created_at  timestamptz not null default now()
);
create index if not exists staff_messages_doctor_idx on public.staff_messages (doctor_id, created_at desc);

-- ---------- مدفوعات اشتراكات المرضى (دخل المنصة للأدمن) ----------
-- مفيش جدول اشتراكات في الـ migrations الحالية، فده الجدول الوحيد اللي بيغذّي دخل الأدمن لحد ما يتعمل اشتراكات حقيقية.
create table if not exists public.subscription_payments (
  id         uuid primary key default gen_random_uuid(),
  patient_id uuid references public.patients(id) on delete set null,
  amount     numeric(10,2) not null check (amount >= 0),
  paid_at    timestamptz not null default now()
);
create index if not exists subscription_payments_paid_idx on public.subscription_payments (paid_at);

-- =====================================================================
-- المنطق التلقائي (Triggers)
-- =====================================================================

-- 1) لما الأسستنت يسجّل مريض: رقم في الطابور + كشف ولا إعادة تلقائياً + السعر من قايمة الأسعار
create or replace function public.trg_visit_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rev   public.followups%rowtype;
  v_price jsonb;
begin
  -- نقفل اليوم ده للدكتور عشان رقم الطابور ما يتكررش لو اتنين سجلوا مع بعض
  perform pg_advisory_xact_lock(hashtext(new.doctor_id::text || ':' || new.visit_date::text));

  new.registered_by := coalesce(new.registered_by, auth.uid());
  select coalesce(max(queue_no), 0) + 1 into new.queue_no
    from public.visits where doctor_id = new.doctor_id and visit_date = new.visit_date;

  select price_list into v_price from public.doctors where id = new.doctor_id;

  -- عنده إعادة محجوزة (النهارده أو فاتت ولسه ما جاش)؟ يبقى إعادة مش كشف
  select * into v_rev from public.followups
   where doctor_id = new.doctor_id and patient_id = new.patient_id
     and status = 'scheduled'
     and (scheduled_at at time zone 'Africa/Cairo')::date <= new.visit_date
   order by scheduled_at desc limit 1;

  if found then
    new.kind       := 'revisit';
    new.revisit_id := v_rev.id;
    new.fee        := coalesce((v_price->>'revisit')::numeric, 0);
    update public.followups set status = 'done', updated_at = now() where id = v_rev.id;
  else
    new.kind := 'visit';
    new.fee  := coalesce((v_price->>'visit')::numeric, 0);
  end if;
  return new;
end $$;

drop trigger if exists visit_before_insert on public.visits;
create trigger visit_before_insert before insert on public.visits
  for each row execute function public.trg_visit_before_insert();

-- 2) وقت ما الدكتور يعلّم ✓ أو يخلّص
create or replace function public.trg_visit_status_times() returns trigger
language plpgsql as $$
begin
  if new.status = 'called' and old.status is distinct from 'called' then
    new.called_at := now();
  elsif new.status = 'done' and old.status is distinct from 'done' then
    new.done_at := now();
  elsif new.status = 'waiting' then
    new.called_at := null;
  end if;
  return new;
end $$;

drop trigger if exists visit_status_times on public.visits;
create trigger visit_status_times before update of status on public.visits
  for each row execute function public.trg_visit_status_times();

-- 3) يوم الإعادة في آخر الروشتة ⇒ متابعة مجدولة تلقائياً (9 صباحاً بتوقيت القاهرة)
create or replace function public.trg_prescription_revisit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.next_visit is null or new.patient_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.next_visit is not distinct from old.next_visit then return new; end if;

  update public.followups
     set scheduled_at = (new.next_visit + time '09:00') at time zone 'Africa/Cairo',
         updated_at   = now()
   where prescription_id = new.id and status = 'scheduled';
  if not found then
    insert into public.followups (patient_id, doctor_id, scheduled_at, title, created_by, prescription_id)
    values (new.patient_id, new.doctor_id,
            (new.next_visit + time '09:00') at time zone 'Africa/Cairo',
            'إعادة بعد الروشتة', new.created_by, new.id);
  end if;
  return new;
end $$;

drop trigger if exists prescription_revisit on public.prescriptions;
create trigger prescription_revisit after insert or update of next_visit on public.prescriptions
  for each row execute function public.trg_prescription_revisit();

-- 4) الإعادات اللي فات ميعادها بأكتر من 7 أيام من غير ما المريض ييجي ⇒ missed
-- الدكتور يقدر يعلّم إعاداته، والأدمن يقدر على الكل، والـ cron (auth.uid() = null) يقدر على الكل.
create or replace function public.mark_missed_revisits() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.followups set status = 'missed', updated_at = now()
   where status = 'scheduled'
     and (scheduled_at at time zone 'Africa/Cairo')::date < (now() at time zone 'Africa/Cairo')::date - 7
     and (auth.uid() is null or doctor_id = auth.uid() or public.is_admin());
  get diagnostics n = row_count;
  return n;
end $$;

-- =====================================================================
-- دوال سريعة للشاشات
-- =====================================================================

-- طابور النهارده للدكتور/الأسستنت
create or replace function public.today_queue(p_doctor uuid)
returns setof public.visits language sql stable security definer set search_path = public as $$
  select * from public.visits
   where doctor_id = p_doctor
     and visit_date = (now() at time zone 'Africa/Cairo')::date
     and public.is_clinic_member(p_doctor)
   order by queue_no;
$$;

-- الدخل الشهري للدكتور (آخر N شهر): كشوفات + إعادات، بس اللي اتعلّم ✓ أو خلص
create or replace function public.doctor_monthly_income(p_doctor uuid, p_months int default 12)
returns table (month date, visits_count int, revisits_count int,
               visits_income numeric, revisits_income numeric, total numeric)
language sql stable security definer set search_path = public as $$
  select date_trunc('month', visit_date)::date,
         (count(*) filter (where kind = 'visit'))::int,
         (count(*) filter (where kind = 'revisit'))::int,
         coalesce(sum(fee) filter (where kind = 'visit'), 0),
         coalesce(sum(fee) filter (where kind = 'revisit'), 0),
         coalesce(sum(fee), 0)
    from public.visits
   where doctor_id = p_doctor
     and status in ('called','done')
     and visit_date >= (date_trunc('month', now()) - make_interval(months => p_months - 1))::date
     and (auth.uid() = p_doctor or public.is_admin())
   group by 1 order by 1;
$$;

-- دخل المنصة الشهري للأدمن (مدفوعات الاشتراكات)
create or replace function public.admin_monthly_income(p_months int default 12)
returns table (month date, payments_count int, total numeric)
language sql stable security definer set search_path = public as $$
  select date_trunc('month', paid_at)::date, count(*)::int, coalesce(sum(amount), 0)
    from public.subscription_payments
   where paid_at >= date_trunc('month', now()) - make_interval(months => p_months - 1)
     and public.is_admin()
   group by 1 order by 1;
$$;

-- =====================================================================
-- RLS
-- =====================================================================
alter table public.drugs             enable row level security;
alter table public.visits            enable row level security;
alter table public.diagnosis_notes   enable row level security;
alter table public.staff_messages    enable row level security;
alter table public.subscription_payments enable row level security;

-- الأدوية: الدكتور بس
drop policy if exists drugs_owner on public.drugs;
create policy drugs_owner on public.drugs for all
  using (auth.uid() = doctor_id or public.is_admin())
  with check (auth.uid() = doctor_id or public.is_admin());

-- الطابور: الدكتور وأسستنته يسجّلوا ويشوفوا. التعليم ✓ / خلص / إلغاء للدكتور بس. المريض يشوف زياراته.
drop policy if exists visits_staff_read on public.visits;
create policy visits_staff_read on public.visits for select
  using (public.is_clinic_member(doctor_id) or patient_id = auth.uid());

drop policy if exists visits_staff_insert on public.visits;
create policy visits_staff_insert on public.visits for insert
  with check (public.is_clinic_member(doctor_id));

drop policy if exists visits_doctor_update on public.visits;
create policy visits_doctor_update on public.visits for update
  using (auth.uid() = doctor_id or public.is_admin())
  with check (auth.uid() = doctor_id or public.is_admin());

drop policy if exists visits_doctor_delete on public.visits;
create policy visits_doctor_delete on public.visits for delete
  using (auth.uid() = doctor_id or public.is_admin());

-- التشخيص: الدكتور بس يكتب. المريض يشوف اللي اتعلّم "يظهر للمريض". الأسستنت ما يشوفوش خالص.
drop policy if exists dx_doctor on public.diagnosis_notes;
create policy dx_doctor on public.diagnosis_notes for all
  using (auth.uid() = doctor_id or public.is_admin())
  with check (auth.uid() = doctor_id or public.is_admin());

drop policy if exists dx_patient_read on public.diagnosis_notes;
create policy dx_patient_read on public.diagnosis_notes for select
  using (patient_id = auth.uid() and visible_to_patient);

-- الرسايل: الدكتور وأسستنته يقروا ويبعتوا. القرار (قراءة/قبول/رفض) للدكتور بس.
drop policy if exists msgs_read on public.staff_messages;
create policy msgs_read on public.staff_messages for select
  using (public.is_clinic_member(doctor_id));

drop policy if exists msgs_send on public.staff_messages;
create policy msgs_send on public.staff_messages for insert
  with check (public.is_clinic_member(doctor_id) and sender_id = auth.uid());

drop policy if exists msgs_decide on public.staff_messages;
create policy msgs_decide on public.staff_messages for update
  using (auth.uid() = doctor_id or public.is_admin())
  with check (auth.uid() = doctor_id or public.is_admin());

drop policy if exists msgs_delete on public.staff_messages;
create policy msgs_delete on public.staff_messages for delete
  using (sender_id = auth.uid() or public.is_admin());

-- مدفوعات الاشتراكات: الأدمن بس
drop policy if exists subs_admin on public.subscription_payments;
create policy subs_admin on public.subscription_payments for all
  using (public.is_admin()) with check (public.is_admin());

-- صلاحيات الجداول: الـ RLS فوق بيحدد مين يعمل إيه
revoke all on public.drugs, public.visits, public.diagnosis_notes,
              public.staff_messages, public.subscription_payments from anon;
grant select, insert, update, delete on public.drugs, public.visits, public.diagnosis_notes,
              public.staff_messages to authenticated;
grant select, insert, update, delete on public.subscription_payments to authenticated;

-- =====================================================================
-- التحديث اللحظي: نفس نظام الـ pings الموجود (0019) — الشاشات بتتحدث من غير ما نفتح publication جديد
-- =====================================================================
drop trigger if exists sync_visits on public.visits;
create trigger sync_visits after insert or update or delete on public.visits
  for each row execute function public._sync_ping('queue');

drop trigger if exists sync_staff_messages on public.staff_messages;
create trigger sync_staff_messages after insert or update or delete on public.staff_messages
  for each row execute function public._sync_ping('staff');

drop trigger if exists sync_diagnosis_notes on public.diagnosis_notes;
create trigger sync_diagnosis_notes after insert or update or delete on public.diagnosis_notes
  for each row execute function public._sync_ping('medical');

grant execute on function public.clinic_patients(uuid), public.today_queue(uuid), public.doctor_monthly_income(uuid, int),
  public.admin_monthly_income(int), public.mark_missed_revisits(), public.is_clinic_member(uuid)
  to authenticated;

notify pgrst, 'reload schema';
