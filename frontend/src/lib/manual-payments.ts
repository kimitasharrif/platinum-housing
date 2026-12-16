export const manualPaymentMethods: Record<string, string> = {
  manual_transfer: 'Bank transfer',
  bank_transfer: 'Bank transfer',
  cash: 'Cash',
  check: 'Check',
  money_order: 'Money order',
}

export function manualPaymentMethodLabel(code: string) {
  return manualPaymentMethods[code] ?? code.replaceAll('_',' ')
}
