export type Mail = { to: string; subject: string; text: string; html: string; idempotencyKey: string }
type SendResult = { status: 'sent' | 'retry' | 'failed'; providerId?: string }
export const officialSender = 'platinumhousingsolutions@gmail.com'
const senderName = 'Platinum Housing Solutions'

export function resendAdapter(key: string, from: string, fetcher = fetch) {
  return async ({ to,subject,text,html,idempotencyKey }: Mail): Promise<SendResult> => {
    const response = await fetcher('https://api.resend.com/emails', {
      method:'POST',redirect:'error',signal:AbortSignal.timeout(5000),
      headers:{Authorization:'Bearer '+key,'Content-Type':'application/json','Idempotency-Key':idempotencyKey},
      body:JSON.stringify({ from:senderName+' <'+from+'>',reply_to:officialSender,to:[to],subject,text,html }),
    })
    if (response.status===429 || response.status>=500) return {status:'retry'}
    if (!response.ok) return {status:'failed'}
    const data=await response.json()
    return typeof data?.id==='string' && /^[A-Za-z0-9._-]{1,100}$/.test(data.id)
      ? {status:'sent',providerId:data.id} : {status:'retry'}
  }
}

export type GmailTransport = {
  sendMail(message: {from: {name: string; address: string}; to: string; replyTo: string; subject: string;
    text: string; html: string; messageId: string }): Promise<{accepted: unknown[]}>
}

export function gmailAdapter(transport: GmailTransport) {
  return async ({to,subject,text,html,idempotencyKey}: Mail): Promise<SendResult> => {
    if (!/^phs-notification-[0-9a-f-]{36}$/i.test(idempotencyKey)) return {status:'failed'}
    try {
      const result=await transport.sendMail({
        from:{name:senderName,address:officialSender},to,replyTo:officialSender,subject,text,html,
        messageId:'<'+idempotencyKey+'@gmail.com>',
      })
      return result.accepted.length===1 ? {status:'sent',providerId:idempotencyKey} : {status:'failed'}
    } catch (error) {
      const code=error && typeof error==='object' && 'responseCode' in error ? error.responseCode : undefined
      // Only retry an explicit temporary refusal. A lost connection may hide an acceptance.
      return typeof code==='number' && code>=400 && code<500 ? {status:'retry'} : {status:'failed'}
    }
  }
}
