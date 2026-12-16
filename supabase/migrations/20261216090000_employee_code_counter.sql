-- A new employee always gets a NEW reference number (employee_code).
--
-- The form worked the next code out in the browser: the highest "EMP-NNNN" the
-- signed-in user could read, plus one. That handed out an old number when:
--   • the highest-numbered employee had been deleted — their number came back,
--     and the attendance devices match punches by this code, so the old
--     person's history could attach to the new one;
--   • some employees were hidden from the user by row-level security;
--   • a code was stored with a space or in a slightly different format.
--
-- Fix: one counter row that only ever goes UP, kept by the database.
--   peek_employee_code()  – the code the next employee will get (no change);
--                           shown in the form when it opens.
--   next_employee_code()  – claims that code (moves the counter on); called
--                           when the new employee is saved.
-- Both read every employee (SECURITY DEFINER), skip any code already in use,
-- and never go below the highest number ever issued.
--
-- RUN ON boswa-live. Creates one small table and two functions; changes no
-- employee data. Idempotent.

CREATE TABLE IF NOT EXISTS public.hr_code_counters (
  name        text PRIMARY KEY,
  last_number integer NOT NULL DEFAULT 0
);
ALTER TABLE public.hr_code_counters ENABLE ROW LEVEL SECURITY;
-- No policies: only the functions below (SECURITY DEFINER) read or write it.

-- Highest number currently used by any employee code shaped like EMP-0042,
-- EMP0042, emp-0042 or with stray spaces.
CREATE OR REPLACE FUNCTION public._max_employee_code_number()
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce(max((regexp_match(upper(btrim(employee_code)), '^EMP[- ]?0*([0-9]+)$'))[1]::integer), 0)
  FROM public.employees
  WHERE upper(btrim(employee_code)) ~ '^EMP[- ]?[0-9]+$';
$$;

-- Seed the counter once from the codes in use today.
INSERT INTO public.hr_code_counters (name, last_number)
VALUES ('employee', public._max_employee_code_number())
ON CONFLICT (name) DO UPDATE
  SET last_number = greatest(public.hr_code_counters.last_number, EXCLUDED.last_number);

CREATE OR REPLACE FUNCTION public.peek_employee_code()
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  n integer;
  code text;
BEGIN
  SELECT greatest(coalesce((SELECT last_number FROM public.hr_code_counters WHERE name = 'employee'), 0),
                  public._max_employee_code_number()) + 1
    INTO n;
  LOOP
    code := 'EMP-' || lpad(n::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.employees WHERE upper(btrim(employee_code)) = code);
    n := n + 1;
  END LOOP;
  RETURN code;
END;
$$;

CREATE OR REPLACE FUNCTION public.next_employee_code()
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  n integer;
  code text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid()
      AND ur.role::text IN ('super_admin', 'hr')   -- the roles that may add employees
  ) THEN
    RAISE EXCEPTION 'Not allowed to issue employee codes';
  END IF;

  INSERT INTO public.hr_code_counters (name, last_number) VALUES ('employee', 0)
  ON CONFLICT (name) DO NOTHING;
  -- Lock the counter so two people saving at once get different codes.
  SELECT last_number INTO n FROM public.hr_code_counters WHERE name = 'employee' FOR UPDATE;
  n := greatest(n, public._max_employee_code_number()) + 1;
  LOOP
    code := 'EMP-' || lpad(n::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.employees WHERE upper(btrim(employee_code)) = code);
    n := n + 1;
  END LOOP;
  UPDATE public.hr_code_counters SET last_number = n WHERE name = 'employee';
  RETURN code;
END;
$$;

REVOKE ALL ON FUNCTION public._max_employee_code_number() FROM public;
REVOKE ALL ON FUNCTION public.peek_employee_code() FROM public;
REVOKE ALL ON FUNCTION public.next_employee_code() FROM public;
GRANT EXECUTE ON FUNCTION public.peek_employee_code() TO authenticated;
GRANT EXECUTE ON FUNCTION public.next_employee_code() TO authenticated;

-- Verify (run after applying):
--   select public.peek_employee_code();          -- e.g. EMP-0043
--   select * from public.hr_code_counters;       -- employee | 42
