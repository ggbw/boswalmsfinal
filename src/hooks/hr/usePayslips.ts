import { useCallback, useEffect, useState } from 'react';
import { supabase } from '@/integrations/supabase/client';

export interface PayslipBreakdownLine {
  description: string;
  code: string;
  amount: number;
  hours?: number | null;
  isTaxable?: boolean;
}

export interface Payslip {
  id: string;
  reference: string;
  employee_id: string | null;
  period_from: string;
  period_to: string;
  payslip_name: string | null;
  basic_salary: number;
  gross_salary: number;
  total_deductions: number;
  paye_tax: number;
  net_salary: number;
  earnings_breakdown: PayslipBreakdownLine[];
  deductions_breakdown: PayslipBreakdownLine[];
  benefits_breakdown: PayslipBreakdownLine[];
  status: 'draft' | 'confirmed' | 'cancelled';
  notes: string | null;
  created_at: string;
}

export interface PayslipWithEmployee extends Payslip {
  employee_name?: string | null;
  employee_code?: string | null;
}

export function usePayslips(opts?: { employeeId?: string }) {
  const [payslips, setPayslips] = useState<PayslipWithEmployee[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const refetch = useCallback(async () => {
    setLoading(true);
    setError(null);
    let q = supabase
      .from('payslips')
      .select('*, employees(employee_name, employee_code)')
      .order('period_to', { ascending: false });
    if (opts?.employeeId) q = q.eq('employee_id', opts.employeeId);
    const { data, error: err } = await q;
    if (err) {
      setError(err.message);
      setPayslips([]);
    } else {
      setPayslips(
        (data ?? []).map((r: Record<string, unknown>) => ({
          ...(r as unknown as Payslip),
          employee_name: (r.employees as { employee_name?: string } | null)?.employee_name ?? null,
          employee_code: (r.employees as { employee_code?: string } | null)?.employee_code ?? null,
        })),
      );
    }
    setLoading(false);
  }, [opts?.employeeId]);

  useEffect(() => { void refetch(); }, [refetch]);

  return { payslips, loading, error, refetch };
}

/**
 * Highest PAY/ number among the payslips this user can read, plus one. Only a
 * fallback for when the database counter is not installed. It used to take the
 * most recently CREATED payslip instead — and a payslip with no created_at sorts
 * first, so every new payslip got the same number (PAY/0070).
 */
async function browserNextReference(): Promise<string> {
  let max = 0;
  for (let from = 0; from < 200_000; from += 1000) {
    const { data, error } = await supabase.from('payslips').select('id,reference')
      .order('id', { ascending: true }).range(from, from + 999);
    if (error) return `PAY/${String(Date.now()).slice(-6)}`;
    for (const r of (data ?? []) as Array<{ reference: string | null }>) {
      const m = /^PAY[/ -]?0*(\d+)$/.exec((r.reference || '').trim().toUpperCase());
      if (m && Number(m[1]) > max) max = Number(m[1]);
    }
    if (!data || data.length < 1000) break;
  }
  return `PAY/${String(max + 1).padStart(4, '0')}`;
}

/** The reference the next payslip will get — shown on a new payslip; not used up. */
export async function nextPayslipReference(): Promise<string> {
  const { data, error } = await supabase.rpc('peek_payslip_reference' as never);
  if (!error && typeof data === 'string' && data) return data;
  return browserNextReference();
}

/**
 * Claim a payslip reference at the moment of saving. The database counter only
 * goes up, so each payslip — including every one in a batch — gets its own number.
 */
export async function claimPayslipReference(): Promise<string> {
  const { data, error } = await supabase.rpc('next_payslip_reference' as never);
  if (!error && typeof data === 'string' && data) return data;
  return browserNextReference();
}
