import { useRef, useState } from 'react'
import { Button } from '../../components/ui/Button'
import { AdminDataError, runReleaseCommand, useAdminQuery } from './admin-data'
import type { Page } from './admin-data'
import { dollars, formText } from './admin-format'
import { Field } from './AdminReleaseUi'
import { CommandDialog, Facts, LoadState } from './AdminUi'
import { propertyPayload, propertyRegions, propertyTypes } from './property-validation'

export type Property = { id: string; label: string; landlord_id: string; landlord: string; housing_type: string; address_line: string; city: string; region: string
  postal_code: string; bedrooms: number; rent_cents: number; deposit_cents: number | null; available_on: string | null
  requirements_summary: string | null; source_url: string | null; state: string; version: number; valid_until: string | null; eligible: boolean }
type LandlordChoice = {id:string;display_name:string;verified_at:string | null}
const steps = ['Property details','Landlord or property manager','Rental information','Review and save']

export function PropertyEditor({ row,onClose,onDone }: {row?:Property;onClose:()=>void;onDone:(id:string|undefined,label:string)=>void}) {
  const [step,setStep]=useState(0)
  const [search,setSearch]=useState('')
  const [landlord,setLandlord]=useState<LandlordChoice | null>(row ? {id:row.landlord_id,display_name:row.landlord,verified_at:null} : null)
  const [landlordMode,setLandlordMode]=useState(false)
  const [busy,setBusy]=useState(false)
  const pending=useRef(false)
  const landlordAttempt=useRef<{payload:string;key:string} | null>(null)
  const [error,setError]=useState('')
  const [review,setReview]=useState<ReturnType<typeof propertyPayload> | null>(null)
  const query=useAdminQuery<Page<LandlordChoice>,'inventory_list'>('inventory_list',{
    p_kind:'landlords',p_state:'active',p_query:search || undefined,p_limit:50,
  },step===1)
  const choices=query.data?.items ?? []
  function format(form:FormData) {
    try{return propertyPayload(form,row?.version)}
    catch(error){throw new AdminDataError(error instanceof Error ? error.message : 'Check the property details.')}
  }
  async function register(form:HTMLFormElement) {
    if (pending.current) return
    const data=new FormData(form)
    const payload={displayName:formText(data,'newName'),contactName:formText(data,'newContact'),email:formText(data,'newEmail'),
      phone:formText(data,'newPhone'),state:'active'}
    if (!payload.displayName) {setError('Enter the landlord or company name.');return}
    const inputs=Array.from(form.querySelectorAll<HTMLInputElement>('input[data-new-landlord]'))
    if (!inputs.every(input=>input.reportValidity())) return
    const body=JSON.stringify(payload)
    const previous=landlordAttempt.current
    const key=previous?.payload===body ? previous.key : crypto.randomUUID()
    landlordAttempt.current={payload:body,key}
    pending.current=true;setBusy(true);setError('')
    try {
      const created=await runReleaseCommand('landlord.save',null,payload,key)
      if (!created.id) throw new Error('No record')
      setLandlord({id:created.id,display_name:payload.displayName,verified_at:null})
      setLandlordMode(false); query.reload()
    } catch (failure) {setError(failure instanceof AdminDataError ? failure.message : 'The landlord could not be registered. Try again.')}
    finally {pending.current=false;setBusy(false)}
  }
  return <CommandDialog title={row ? 'Edit property' : 'Add property'} id={row?.id ?? null} action="property.save"
    submitLabel="Save property" submitDisabled={step!==3 || busy} format={format} run={runReleaseCommand} onClose={onClose}
    onDone={id=>onDone(id,review?.label ?? row?.label ?? '')}>
    <p className="text-sm font-semibold text-navy" role="status">Step {step+1} of 4 · {steps[step]}</p>
    <fieldset hidden={step!==0} className={step===0 ? 'grid gap-3' : 'hidden'}>
      <Field label="Property name"><input className="admin-input" name="label" defaultValue={row?.label} required maxLength={120} /></Field>
      <Field label="Property type"><select className="admin-input" name="type" defaultValue={row?.housing_type ?? 'apartment'}>
        {Object.entries(propertyTypes).map(([value,label])=><option key={value} value={value}>{label}</option>)}
      </select></Field>
      <Field label="Street address"><input className="admin-input" name="address" defaultValue={row?.address_line} required maxLength={180} /></Field>
      <Field label="Unit number (optional)"><input className="admin-input" name="unit" maxLength={25} /></Field>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="City"><input className="admin-input" name="city" defaultValue={row?.city} required maxLength={100} /></Field>
        <Field label="State or district"><select className="admin-input" name="region" defaultValue={row?.region ?? ''} required>
          <option value="">Choose a state</option>{propertyRegions.map(region=><option key={region}>{region}</option>)}
        </select></Field>
        <Field label="ZIP code"><input className="admin-input" name="postal" defaultValue={row?.postal_code} required maxLength={10} pattern="[0-9]{5}(-[0-9]{4})?" /></Field>
        <Field label="Bedrooms (0 for studio)"><input className="admin-input" name="bedrooms" type="number" defaultValue={row?.bedrooms} min={0} max={20} required /></Field>
      </div>
    </fieldset>
    <fieldset hidden={step!==1} className={step===1 ? 'grid gap-3' : 'hidden'}>
      <input type="hidden" name="landlord" value={landlord?.id ?? ''} />
      <Field label="Search active landlords"><input type="search" className="admin-input" maxLength={80}
        placeholder="Search by landlord or company name" onChange={event=>setSearch(event.target.value.trim())} /></Field>
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      <Field label="Select landlord"><select className="admin-input" value={landlord?.id ?? ''} onChange={event=>{
        setLandlord(choices.find(choice=>choice.id===event.target.value) ?? null)
      }}>
        <option value="">Choose a landlord</option>
        {landlord && !choices.some(choice=>choice.id===landlord.id) && <option value={landlord.id}>{landlord.display_name}</option>}
        {choices.map(choice=><option key={choice.id} value={choice.id}>{choice.display_name}{choice.verified_at ? ' · Verified' : ''}</option>)}
      </select></Field>
      <Button type="button" variant="outline" disabled={busy} onClick={()=>{setLandlordMode(!landlordMode);setError('')}}>
        {landlordMode ? 'Cancel landlord registration' : 'Register new landlord'}
      </Button>
      {landlordMode && <div className="grid gap-3 rounded-panel border border-line p-3">
        <Field label="Landlord or company name"><input className="admin-input" name="newName" maxLength={120} /></Field>
        <Field label="Contact person"><input className="admin-input" name="newContact" maxLength={120} /></Field>
        <Field label="Landlord email"><input data-new-landlord className="admin-input" name="newEmail" type="email" maxLength={254} /></Field>
        <Field label="Landlord phone with country code"><input data-new-landlord className="admin-input" name="newPhone" type="tel" pattern="\+[1-9][0-9]{7,14}" /></Field>
        <p className="text-sm text-muted">New landlords start unverified. Verify their identity and authority from Landlords.</p>
        <Button type="button" variant="navy" disabled={busy} onClick={event=>{const form=event.currentTarget.form;if(form) void register(form)}}>
          {busy ? 'Registering…' : 'Save and select landlord'}
        </Button>
      </div>}
    </fieldset>
    <fieldset hidden={step!==2} className={step===2 ? 'grid gap-3' : 'hidden'}>
      <Field label="Monthly rent in USD"><input className="admin-input" name="rent" type="number" min=".01" max="1000000" step=".01" defaultValue={row && row.rent_cents/100} required /></Field>
      <Field label="Security deposit in USD"><input className="admin-input" name="deposit" type="number" min="0" max="1000000" step=".01" defaultValue={row?.deposit_cents == null ? '' : row.deposit_cents/100} /></Field>
      <Field label="Availability date"><input className="admin-input" name="available" type="date" defaultValue={row?.available_on ?? ''} /></Field>
      <Field label="Original HTTPS listing URL"><input className="admin-input" name="source" type="url" maxLength={500} defaultValue={row?.source_url ?? ''} /></Field>
      <Field label="Landlord-confirmed rental requirements"><textarea className="admin-input" name="requirements" maxLength={1000} defaultValue={row?.requirements_summary ?? ''} /></Field>
    </fieldset>
    {step===3 && review && <div className="grid gap-3">
      <Facts items={[
        ['Property',review.label],['Address',review.address+', '+review.city+', '+review.region+' '+review.postalCode],
        ['Property type',propertyTypes[review.housingType as keyof typeof propertyTypes]],['Bedrooms',review.bedrooms],
        ['Landlord',landlord?.display_name],['Monthly rent',dollars(review.rentCents)],
        ['Security deposit',review.depositCents===null ? 'Not provided' : dollars(review.depositCents)],
        ['Availability date',review.availableOn ?? 'Not provided'],['Listing URL',review.sourceUrl || 'Not provided'],
        ['Rental requirements',review.requirements || 'Not provided'],['Initial status','Candidate'],
      ]} />
      <p className="text-sm text-muted">After saving, use Verify to record legitimate availability evidence and its validity period. Rent and property deposits are separate from service fees.</p>
    </div>}
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
    <div className="flex gap-2">
      {step>0 && <Button type="button" variant="outline" disabled={busy} onClick={()=>{setError('');setStep(step-1)}}>Back</Button>}
      {step<3 && <Button type="button" variant="navy" disabled={busy || (step===1 && landlordMode)} onClick={event=>{
        const form=event.currentTarget.form
        if (!form) return
        setError('')
        const fields=Array.from(form.querySelectorAll<HTMLInputElement>('fieldset:not([hidden]) input,fieldset:not([hidden]) select'))
        if (!fields.every(field=>field.reportValidity())) return
        if (step===1 && !landlord){setError('Select or register a landlord.');return}
        if (step===2) {
          try {setReview(format(new FormData(form)))}
          catch(failure){setError(failure instanceof Error ? failure.message : 'Check the property details.');return}
        }
        setStep(step+1)
      }}>Next</Button>}
    </div>
  </CommandDialog>
}
