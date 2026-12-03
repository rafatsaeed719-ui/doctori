-- Tests for 20261203_clinic_flow.sql (clinic flow). Run after part1, part2 and the migration.
-- Each check prints PASS / FAIL; the last line counts the failures.
\set QUIET on
set client_min_messages = warning;

create temp table if not exists chk (name text, ok boolean);
delete from chk;
grant all on chk to public;

-- ---------- fixtures (as superuser) ----------
insert into auth.users (id, email, raw_user_meta_data) values
  ('c1000000-0000-0000-0000-000000000001', 'cf.doc@test.local', '{"full_name":"د. دكتور الطابور"}'),
  ('c1000000-0000-0000-0000-000000000002', 'cf.asst@test.local', '{"full_name":"أسستنت الطابور"}'),
  ('c1000000-0000-0000-0000-000000000003', 'cf.pat1@test.local', '{"full_name":"مريض الطابور الأول"}'),
  ('c1000000-0000-0000-0000-000000000004', 'cf.pat2@test.local', '{"full_name":"مريض الطابور التاني"}'),
  ('c1000000-0000-0000-0000-000000000005', 'cf.admin@test.local', '{"full_name":"أدمن الطابور"}'),
  ('c1000000-0000-0000-0000-000000000006', 'cf.doc2@test.local', '{"full_name":"دكتور تاني"}');

insert into profiles (id, role, full_name, email) values
  ('c1000000-0000-0000-0000-000000000001', 'doctor',    'د. دكتور الطابور', 'cf.doc@test.local'),
  ('c1000000-0000-0000-0000-000000000002', 'assistant', 'أسستنت الطابور',   'cf.asst@test.local'),
  ('c1000000-0000-0000-0000-000000000003', 'patient',   'مريض الطابور الأول', 'cf.pat1@test.local'),
  ('c1000000-0000-0000-0000-000000000004', 'patient',   'مريض الطابور التاني', 'cf.pat2@test.local'),
  ('c1000000-0000-0000-0000-000000000005', 'admin',     'أدمن الطابور',     'cf.admin@test.local'),
  ('c1000000-0000-0000-0000-000000000006', 'doctor',    'دكتور تاني',       'cf.doc2@test.local')
on conflict (id) do update set role = excluded.role, full_name = excluded.full_name;

insert into doctors (id, status, price_list) values
  ('c1000000-0000-0000-0000-000000000001', 'verified', '{"visit":150,"revisit":50}'),
  ('c1000000-0000-0000-0000-000000000006', 'verified', '{"visit":200}')
on conflict (id) do update set status = 'verified', price_list = excluded.price_list;
insert into patients (id) values
  ('c1000000-0000-0000-0000-000000000003'), ('c1000000-0000-0000-0000-000000000004')
on conflict (id) do nothing;

insert into doctor_assistants (doctor_id, assistant_id, can_bookings)
values ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000002', true);

-- ---------- 1) assistant registers patients: queue numbers + fee from the doctor's price list ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);

insert into visits (doctor_id, patient_id) values
  ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000003');
insert into visits (doctor_id, patient_id) values
  ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000004');
reset role;

insert into chk select 'queue: first patient is #1 (visit)',
  (select queue_no = 1 and kind = 'visit' and fee = 150 from visits where patient_id = 'c1000000-0000-0000-0000-000000000003');
insert into chk select 'queue: second patient is #2',
  (select queue_no = 2 from visits where patient_id = 'c1000000-0000-0000-0000-000000000004');

insert into care_links (patient_id, doctor_id, status)
values ('c1000000-0000-0000-0000-000000000003', 'c1000000-0000-0000-0000-000000000001', 'active'),
       ('c1000000-0000-0000-0000-000000000004', 'c1000000-0000-0000-0000-000000000001', 'active');

-- ---------- 2) a scheduled follow-up today ⇒ next registration becomes a revisit ----------
insert into followups (patient_id, doctor_id, scheduled_at, title, created_by)
values ('c1000000-0000-0000-0000-000000000003', 'c1000000-0000-0000-0000-000000000001',
        now() - interval '2 days', 'متابعة يدوية', 'c1000000-0000-0000-0000-000000000001');

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
insert into visits (doctor_id, patient_id)
values ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000003');
reset role;

insert into chk select 'revisit: overdue follow-up makes it a revisit at the revisit price',
  (select kind = 'revisit' and fee = 50 and revisit_id is not null from visits
    where patient_id = 'c1000000-0000-0000-0000-000000000003' and kind = 'revisit');
insert into chk select 'revisit: follow-up is marked done once attended',
  (select status = 'done' from followups where patient_id = 'c1000000-0000-0000-0000-000000000003' and title = 'متابعة يدوية');

-- ---------- 3) prescription with a next visit ⇒ scheduled follow-up, updated (not duplicated) ----------
insert into prescriptions (doctor_id, patient_id, patient_name, items, next_visit, created_by)
values ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000004', 'مريض الطابور التاني',
        '[{"name":"باراسيتامول","form":"tablets","dose":"قرص كل 8 ساعات"}]', current_date + 7,
        'c1000000-0000-0000-0000-000000000001');
insert into chk select 'rx: next visit creates one scheduled follow-up at 9am Cairo',
  (select count(*) = 1 from followups where patient_id = 'c1000000-0000-0000-0000-000000000004' and status = 'scheduled'
     and (scheduled_at at time zone 'Africa/Cairo')::time = time '09:00');

update prescriptions set next_visit = current_date + 14
 where patient_id = 'c1000000-0000-0000-0000-000000000004';
insert into chk select 'rx: changing next visit moves the same follow-up (no duplicate)',
  (select count(*) = 1 from followups where patient_id = 'c1000000-0000-0000-0000-000000000004' and status = 'scheduled'
     and (scheduled_at at time zone 'Africa/Cairo')::date = current_date + 14);

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
insert into chk select 'clinic_patients: assistant sees the linked patients for search',
  (select count(*) = 2 from clinic_patients('c1000000-0000-0000-0000-000000000001'));
reset role;

-- ---------- 4) RLS: assistant can register but not mark called / done ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
update visits set status = 'called' where patient_id = 'c1000000-0000-0000-0000-000000000004';
reset role;
insert into chk select 'rls: assistant cannot mark a visit called',
  (select status = 'waiting' from visits where patient_id = 'c1000000-0000-0000-0000-000000000004');

-- doctor marks called + done
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000001', false);
update visits set status = 'called' where patient_id = 'c1000000-0000-0000-0000-000000000004';
reset role;
insert into chk select 'status: doctor marks called and called_at is set',
  (select status = 'called' and called_at is not null from visits where patient_id = 'c1000000-0000-0000-0000-000000000004');

-- ---------- 5) queue visibility ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
insert into chk select 'queue: assistant sees today''s queue of the doctor',
  (select count(*) = 3 from today_queue('c1000000-0000-0000-0000-000000000001'));
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000006', false);
insert into chk select 'queue: other doctor sees no visits of this doctor',
  (select count(*) = 0 from visits where doctor_id = 'c1000000-0000-0000-0000-000000000001');
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000003', false);
insert into chk select 'queue: patient sees only own visits',
  (select count(*) = 2 and bool_and(patient_id = 'c1000000-0000-0000-0000-000000000003') from visits);
reset role;

-- ---------- 6) diagnosis: doctor writes, patient sees only if allowed, assistant never ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000001', false);
insert into diagnosis_notes (doctor_id, patient_id, body, visible_to_patient)
values ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000003', 'سري', false);
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000003', false);
insert into chk select 'dx: patient does not see hidden diagnosis',
  (select count(*) = 0 from diagnosis_notes);
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
insert into chk select 'dx: assistant never sees diagnosis',
  (select count(*) = 0 from diagnosis_notes);
reset role;

-- ---------- 7) staff messages: assistant sends, only doctor decides ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
insert into staff_messages (doctor_id, sender_id, kind, body)
values ('c1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000002', 'request', 'طلب إجازة');
update staff_messages set status = 'approved' where body = 'طلب إجازة';
reset role;
insert into chk select 'msgs: assistant cannot approve a request',
  (select status = 'unread' from staff_messages where body = 'طلب إجازة');

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000001', false);
update staff_messages set status = 'approved' where body = 'طلب إجازة';
reset role;
insert into chk select 'msgs: doctor approves a request',
  (select status = 'approved' from staff_messages where body = 'طلب إجازة');

-- ---------- 8) income: doctor sees own (called/done only); admin-only function for platform income ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000001', false);
insert into chk select 'income: doctor monthly totals count called/done visits only (1 called so far)',
  (select coalesce(sum(visits_count), 0) + coalesce(sum(revisits_count), 0) = 1 from doctor_monthly_income('c1000000-0000-0000-0000-000000000001', 12));
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000002', false);
insert into chk select 'income: assistant cannot read income of the doctor',
  (select count(*) = 0 from doctor_monthly_income('c1000000-0000-0000-0000-000000000001', 12));
reset role;

-- ---------- 9) admin keeps full access (existing is_admin untouched) ----------
set role authenticated;
select set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000005', false);
insert into chk select 'admin: can read every visit',
  (select count(*) = 3 from visits);
reset role;
insert into chk select 'admin: is_admin() still based on profiles.role (not app_admins)',
  (select pg_get_functiondef('public.is_admin'::regproc) like '%profiles%');

-- ---------- 10) missed revisits: only old scheduled ones ----------
insert into followups (patient_id, doctor_id, scheduled_at, title, created_by)
values ('c1000000-0000-0000-0000-000000000004', 'c1000000-0000-0000-0000-000000000001',
        now() - interval '30 days', 'قديمة', 'c1000000-0000-0000-0000-000000000001');
select mark_missed_revisits() as marked \gset
insert into chk select 'missed: old scheduled follow-up is marked missed',
  (:marked >= 1 and (select exists (select 1 from followups where title = 'قديمة' and status = 'missed')));

select 'FAILED: ' || name as result from chk where ok is not true
union all select 'SUMMARY: ' || count(*) filter (where ok is true) || ' passed, '
                              || count(*) filter (where ok is not true) || ' failed' from chk;
