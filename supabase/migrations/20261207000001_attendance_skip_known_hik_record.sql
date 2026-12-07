-- The Hik-Connect sync (scripts/vps/hik-api-sync.mjs) now times each punch by
-- the device clock (deviceTime) instead of the cloud's receipt time
-- (recordTime). A device that was offline uploads its punches late, and the
-- receipt time then shows everyone as arriving when the connection came back.
--
-- Punches are de-duplicated on (device_serial, employee_id, punch_at). A punch
-- stored before 7 Dec 2026 carries its receipt time, so a re-fetch or backfill
-- of that day would bring it back under its device time and insert it a second
-- time. Every Hik-Connect record carries a unique recordGuid: this trigger skips
-- the insert of a record already stored for the same device, whatever its time.
-- Rows without a recordGuid (manual punches) are not affected.
--
-- Safe to run more than once. Run on boswa-live (dwavbotriuabrvhqeshm).
-- No table or column changes, so src/lib/backend/types.ts is unaffected.

create index if not exists idx_records_hik_guid
  on public.attendance_records (device_serial, (raw_row->>'recordGuid'))
  where raw_row ? 'recordGuid';

create or replace function public.attendance_records_skip_known_hik_record()
returns trigger
language plpgsql
set search_path to 'public'
as $$
begin
  if new.raw_row ? 'recordGuid' and exists (
    select 1
      from public.attendance_records r
     where r.device_serial = new.device_serial
       and r.raw_row ? 'recordGuid'
       and r.raw_row->>'recordGuid' = new.raw_row->>'recordGuid'
  ) then
    return null;  -- this Hik-Connect record is already stored
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_records_skip_known_hik_record on public.attendance_records;
create trigger attendance_records_skip_known_hik_record
  before insert on public.attendance_records
  for each row execute function public.attendance_records_skip_known_hik_record();
