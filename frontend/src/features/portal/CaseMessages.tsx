import { useRef, useState } from 'react'
import { useParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { sendCaseMessage, useAdminQuery, uuidPattern } from '../admin/admin-data'
import { LoadState, PageHeading, Panel, RecordLink } from '../admin/AdminUi'
import { Field } from '../admin/AdminReleaseUi'
import { dateTime } from '../admin/admin-format'

type Message = { id: string; sender_kind: 'staff' | 'customer'; body: string; created_at: string }
type Timeline = { available: boolean; messages?: Message[] }
const templates = {
  staff: [['received','Acknowledge customer message'],['clarify','Request clarification through the housing team'],['check_portal','Ask customer to check portal']],
  customer: [['case_update','Request a case update'],['verification_help','Ask for verification help'],['next_steps','Ask about next steps']],
}

export function CaseMessages({ staff = false }: { staff?: boolean }) {
  const { id } = useParams()
  const valid = Boolean(id && uuidPattern.test(id))
  const caseList = useAdminQuery<{ cases: { id: string; reference: string }[] },'portal_read'>('portal_read',{p_view:'summary'},!id && !staff)
  const query = useAdminQuery<Timeline,'case_messages_read'>('case_messages_read',{p_staff:staff,p_case:id ?? ''},valid)
  const [busy,setBusy] = useState(false)
  const [error,setError] = useState('')
  const [sent,setSent] = useState(false)
  const pending = useRef<{ template: string; id: string; caseId: string } | null>(null)
  return <><PageHeading title="Case messages" />
    {!id && !staff ? <Panel title="Choose a housing case">
      <LoadState busy={caseList.busy} error={caseList.error} retry={caseList.reload} />
      {caseList.data && (caseList.data.cases.length ? <ul className="grid gap-3">{caseList.data.cases.map(item=>
        <li key={item.id}><RecordLink to={'/portal/messages/'+item.id}>{item.reference}</RecordLink></li>)}</ul> : <p>No housing cases yet.</p>)}
    </Panel> : <Panel>
      <LoadState busy={query.busy} error={valid ? query.error : 'This case is unavailable.'} retry={query.reload} />
      {query.data && !query.data.available && <p>Messaging is unavailable for this case.</p>}
      {query.data?.available && <>
        {query.data.messages?.length ? <ol className="divide-y divide-line">{query.data.messages.map(message =>
          <li key={message.id} className="py-3">
            <div className="flex flex-wrap gap-3 text-sm text-muted"><span>{message.sender_kind==='staff'?'Housing team':'Customer'}</span>
              <time dateTime={message.created_at}>{dateTime(message.created_at)}</time></div>
            <p className="mt-1">{message.body}</p>
          </li>)}</ol> : <p>No messages for this case yet.</p>}
        <form className="mt-4 flex flex-wrap items-end gap-3 border-t border-line pt-4" onSubmit={async event => {
          event.preventDefault()
          if (!id || busy) return
          const form = event.currentTarget, template = String(new FormData(form).get('template') ?? '')
          if (!pending.current || pending.current.template!==template || pending.current.caseId!==id) {
            pending.current={template,caseId:id,id:crypto.randomUUID()}
          }
          setBusy(true); setError(''); setSent(false)
          try {
            if (!await sendCaseMessage(staff,id,pending.current.id,template)) throw new Error('Message delivery was not confirmed.')
            pending.current=null
            form.reset()
            query.reload()
            setSent(true)
          } catch { setError('Unable to send the message. Try again.') }
          finally { setBusy(false) }
        }}>
          <Field label="Choose a message"><select className="admin-input" name="template" required>
            <option value="">Select a message</option>{templates[staff?'staff':'customer'].map(([key,label])=><option key={key} value={key}>{label}</option>)}
          </select></Field><Button variant="navy" type="submit" disabled={busy}>Send message</Button>
        </form>
        {error && <p role="alert" className="mt-3 text-error">{error}</p>}
        {sent && <p role="status" className="mt-3">Message sent.</p>}
      </>}
    </Panel>}
  </>
}
