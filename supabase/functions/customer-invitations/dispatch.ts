type Target = { email: string; user?: string; customer: string; verified: boolean }

export class OfferMailOutcomeUnknown extends Error {}
export class InvitationProviderRejected extends Error {}

export async function dispatchCustomerInvitation(deps: {
  resolve: () => Promise<Target>
  create: (target: Target) => Promise<string | undefined>
  bind: (user: string) => Promise<unknown>
  send: (target: Target, user: string) => Promise<void>
  accepted: () => Promise<unknown>
}) {
  const target = await deps.resolve()
  const user = target.user || await deps.create(target) || (await deps.resolve()).user
  if (!user) throw new Error('Account setup unavailable')
  await deps.bind(user)
  try {
    await deps.send(target,user)
    await deps.accepted()
  } catch (error) {
    if (error instanceof InvitationProviderRejected) throw error
    // An external timeout can hide a submitted message. The automated path
    // keeps the evidence and hands ambiguity to an operator.
    throw new OfferMailOutcomeUnknown('Invitation submission could not be confirmed')
  }
}
