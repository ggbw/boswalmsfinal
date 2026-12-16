-- Every payslip gets its OWN reference number (PAY/0071, PAY/0072, …).
--
-- The app took the most recently CREATED payslip and added one. payslips.created_at
-- can be NULL, and Postgres sorts NULLs FIRST in descending order — so one old
-- payslip with no created_at was always "the latest", and every new payslip was
-- offered the same number (PAY/0070). A batch run also asked for a number before
-- each insert and could hand two payslips the same one.
--
-- Fix: a counter that only ever goes up, kept by the database (same pattern as
-- employee codes).
--   peek_payslip_reference()  – the number the next payslip will get (no change)
--   next_payslip_reference()  – claims it; called when a payslip is saved
-- Both read every payslip (SECURITY DEFINER), use the highest PAY/ number in use,
-- and skip any number already taken.
--
-- RUN ON boswa-live. Adds one counter row and three functions; changes no
-- payslip. Idempotent. Needs hr_code_counters (created by
-- 20261216090000_employee_code_counter.sql); created here too if missing.

CREATE TABLE IF NOT EXISTS public.hr_code_counters (
  name        text PRIMARY KEY,
  last_number integer NOT NULL DEFAULT 0
);
ALTER TABLE public.hr_code_counters ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public._max_payslip_reference_number()
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce(max((regexp_match(upper(btrim(reference)), '^PAY[/ -]?0*([0-9]+)$'))[1]::integer), 0)
  FROM public.payslips
  WHERE upper(btrim(reference)) ~ '^PAY[/ -]?[0-9]+$';
$$;

INSERT INTO public.hr_code_counters (name, last_number)
VALUES ('payslip', public._max_payslip_reference_number())
ON CONFLICT (name) DO UPDATE
  SET last_number = greatest(public.hr_code_counters.last_number, EXCLUDED.last_number);

CREATE OR REPLACE FUNCTION public.peek_payslip_reference()
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  n integer;
  ref text;
BEGIN
  SELECT greatest(coalesce((SELECT last_number FROM public.hr_code_counters WHERE name = 'payslip'), 0),
                  public._max_payslip_reference_number()) + 1
    INTO n;
  LOOP
    ref := 'PAY/' || lpad(n::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.payslips WHERE upper(btrim(reference)) = ref);
    n := n + 1;
  END LOOP;
  RETURN ref;
END;
$$;

CREATE OR REPLACE FUNCTION public.next_payslip_reference()
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  n integer;
  ref text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid()
      AND ur.role::text IN ('admin', 'super_admin', 'accountant')   -- the roles that may create payslips
  ) THEN
    RAISE EXCEPTION 'Not allowed to issue payslip references';
  END IF;

  INSERT INTO public.hr_code_counters (name, last_number) VALUES ('payslip', 0)
  ON CONFLICT (name) DO NOTHING;
  -- Lock the counter so payslips saved at the same moment get different numbers.
  SELECT last_number INTO n FROM public.hr_code_counters WHERE name = 'payslip' FOR UPDATE;
  n := greatest(n, public._max_payslip_reference_number()) + 1;
  LOOP
    ref := 'PAY/' || lpad(n::text, 4, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.payslips WHERE upper(btrim(reference)) = ref);
    n := n + 1;
  END LOOP;
  UPDATE public.hr_code_counters SET last_number = n WHERE name = 'payslip';
  RETURN ref;
END;
$$;

REVOKE ALL ON FUNCTION public._max_payslip_reference_number() FROM public;
REVOKE ALL ON FUNCTION public.peek_payslip_reference() FROM public;
REVOKE ALL ON FUNCTION public.next_payslip_reference() FROM public;
GRANT EXECUTE ON FUNCTION public.peek_payslip_reference() TO authenticated;
GRANT EXECUTE ON FUNCTION public.next_payslip_reference() TO authenticated;

-- Verify (run after applying):
--   select public.peek_payslip_reference();   -- the next number, e.g. PAY/0071
