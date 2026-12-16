// Fetches employees from Supabase. Mirrors the data shape used by motho2
// HR pages but without depending on motho2's generated `Tables<>` types.
import { useCallback, useEffect, useState } from 'react';
import { supabase } from '@/integrations/supabase/client';

export interface Employee {
  id: string;
  employee_name: string;
  job_title: string | null;
  employee_code: string;
  department: string | null;
  hr_department_id: string | null;
  branch_name: string | null;
  bank_name: string | null;
  joining_date: string | null;
  bank_branch_code: string | null;
  bank_branch_name: string | null;
  account_no: string | null;
  payslip_date: string | null;
  email: string | null;
  mobile_number: string | null;
  basic_salary: number | null;
  gender: string | null;
  status: string | null;
  manager_id: string | null;
  auth_user_id: string | null;
  biometric_id: string | null;
  created_at: string;
  updated_at: string;
}

export interface UseEmployeesResult {
  employees: Employee[];
  loading: boolean;
  error: string | null;
  refetch: () => Promise<void>;
}

/** Number in a code shaped like EMP-0042 / EMP0042 / emp-0042 (spaces ignored). */
function codeNumber(code: string): number | null {
  const m = /^EMP[- ]?0*(\d+)$/.exec((code || '').trim().toUpperCase());
  return m ? Number(m[1]) : null;
}

/**
 * Highest code number visible to this user + 1. Used only when the database
 * counter (peek/next_employee_code) has not been installed. It cannot see
 * employees hidden from this user or numbers of deleted employees, which is
 * why the database counter exists.
 */
async function browserNextCode(): Promise<string> {
  const { data, error } = await supabase.from('employees').select('employee_code');
  if (error) return `EMP-${String(Date.now()).slice(-6)}`;
  let max = 0;
  for (const r of (data ?? []) as Array<{ employee_code: string }>) {
    const n = codeNumber(r.employee_code);
    if (n !== null && n > max) max = n;
  }
  return `EMP-${String(max + 1).padStart(4, '0')}`;
}

/**
 * The code the next new employee will get — shown in the form when it opens.
 * Does not use the number up (see claimEmployeeCode).
 */
export async function nextEmployeeCode(): Promise<string> {
  const { data, error } = await supabase.rpc('peek_employee_code' as never);
  if (!error && typeof data === 'string' && data) return data;
  return browserNextCode();
}

/**
 * Claim a new employee code at the moment of saving. The database counter
 * only ever goes up, so a number is never handed out twice — not even the
 * number of an employee who has since been deleted.
 */
export async function claimEmployeeCode(): Promise<string> {
  const { data, error } = await supabase.rpc('next_employee_code' as never);
  if (!error && typeof data === 'string' && data) return data;
  return browserNextCode();
}

/** True when another employee already has this code (case and spaces ignored). */
export async function employeeCodeTaken(code: string, exceptId?: string): Promise<boolean> {
  const { data } = await supabase.from('employees').select('id, employee_code').ilike('employee_code', `%${code.trim().replace(/[%_]/g, '')}%`);
  const want = code.trim().toUpperCase();
  return ((data ?? []) as Array<{ id: string; employee_code: string }>)
    .some(r => r.id !== exceptId && (r.employee_code || '').trim().toUpperCase() === want);
}

export function useEmployees(): UseEmployeesResult {
  const [employees, setEmployees] = useState<Employee[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const refetch = useCallback(async () => {
    setLoading(true);
    setError(null);
    const { data, error: err } = await supabase
      .from('employees')
      .select('*')
      .order('employee_name', { ascending: true });
    if (err) {
      setError(err.message);
      setEmployees([]);
    } else {
      setEmployees((data ?? []) as Employee[]);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void refetch();
  }, [refetch]);

  return { employees, loading, error, refetch };
}
