import { useState } from 'react'
import type { ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import type { Json } from '../../types/database.types'
import { AdminDataError, runReleaseCommand, useAdminQuery, useReleasePage, uuidPattern } from './admin-data'
import type { CaseRow, Page } from './admin-data'
import { PropertyEditor } from './PropertyEditor'
import type { Property } from './PropertyEditor'
import { propertyDirectoryEnabled } from '../../lib/supabase'
import { propertyCents, propertyRegions, propertyTypes } from './property-validation'
import { dateTime, dollars, formText } from './admin-format'
import { Field, ReleasePager, SearchBox } from './AdminReleaseUi'
import { Badge, CommandDialog, DataTable, Facts, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'

type Landlord = { id: string; display_name: string; contact_name: string | null; email: string | null; phone: string | null; state: string; version: number; verified_at: string | null }
type Match = { id: string; case_id: string; property_id: string; reference: string; label: string; city: string; region: string; state: string
  rationale: string; verified_at: string | null; eligible: boolean; version: number }
type Edit = { title: string; action: string; id: string | null; content: ReactNode; payload: (form: FormData) => Json }
const selectClass = 'admin-input'

function landlordForm(row?: Landlord): Edit {
  return { title: row ? 'Edit landlord' : 'Add landlord', action: 'landlord.save', id: row?.id ?? null,
    payload: (f) => ({ displayName: formText(f, 'name'), contactName: formText(f, 'contact'), email: formText(f, 'email'),
      phone: formText(f, 'phone'), state: formText(f, 'state'), expectedVersion: row?.version }),
    content: <>
      <Field label="Display name"><input name="name" className="admin-input" defaultValue={row?.display_name} required maxLength={120} /></Field>
      <Field label="Contact name"><input name="contact" className="admin-input" defaultValue={row?.contact_name ?? ''} maxLength={120} /></Field>
      <Field label="Email"><input name="email" type="email" className="admin-input" defaultValue={row?.email ?? ''} maxLength={254} /></Field>
      <Field label="Phone with country code"><input name="phone" type="tel" className="admin-input" defaultValue={row?.phone ?? ''} pattern="\+[1-9][0-9]{7,14}" /></Field>
      <Field label="State"><select name="state" className={selectClass} defaultValue={row?.state ?? 'active'}><option value="active">Active</option><option value="inactive">Inactive</option></select></Field>
      {row?.verified_at && <p className="text-sm text-muted">After changing landlord details, verify the landlord and their properties again.</p>}
    </>,
  }
}

function verifyLandlord(row: Landlord): Edit {
  return { title: 'Verify landlord', action: 'landlord.verify', id: row.id,
    payload: (f) => ({ expectedVersion: row.version, evidence: formText(f, 'evidence') }),
    content: <>
      <Field label="Verification reference"><input name="evidence" className="admin-input" required maxLength={160} /></Field>
      <label className="flex gap-2 text-sm"><input type="checkbox" required />I verified the landlord’s identity and authority to offer the property.</label>
    </>,
  }
}

function verifyProperty(row: Property): Edit {
  return { title: 'Verify listing availability', action: 'property.verify', id: row.id,
    payload: (f) => {
      const expiry=new Date(formText(f,'expires'))
      if (!(expiry.getTime()>Date.now() && expiry.getTime()<=Date.now()+30*86400000))
        throw new AdminDataError('Choose a future verification expiry within 30 days.')
      return {expectedVersion:row.version,evidence:formText(f,'evidence'),validUntil:expiry.toISOString()}
    },
    content: <>
      <Field label="Verification reference"><input name="evidence" className="admin-input" required maxLength={160} /></Field>
      <Field label="Availability verification expires"><input name="expires" type="datetime-local" className="admin-input" required /></Field>
      <label className="flex gap-2 text-sm"><input type="checkbox" required />I confirmed the property is legitimate and currently available through an authorized contact.</label>
    </>,
  }
}

function MatchPropertyPicker({caseId}: {caseId:string}) {
  const [search,setSearch]=useState('')
  const [choice,setChoice]=useState<Property | null>(null)
  const housingCase=useAdminQuery<{screening_id:string},'get_case'>('get_case',{p_id:caseId},uuidPattern.test(caseId))
  const screening=useAdminQuery<{city_or_area:string;state:string|null;budget_cents:number;bedrooms:number;desired_move_on:string|null},
    'get_screening'>('get_screening',{p_id:housingCase.data?.screening_id ?? ''},Boolean(housingCase.data?.screening_id))
  const listings=useAdminQuery<Page<Property>,'inventory_list'>('inventory_list',{
    p_kind:'properties',p_state:'verified',p_limit:50,p_query:search || undefined,
  })
  const rows=listings.data?.items.filter(property=>property.eligible) ?? []
  const preferences=screening.data
  const matchesPreference=(property:Property)=>Boolean(preferences &&
    property.rent_cents<=preferences.budget_cents && property.bedrooms===preferences.bedrooms &&
    (!preferences.state || preferences.state===property.region) &&
    (!preferences.desired_move_on || !property.available_on || property.available_on<=preferences.desired_move_on) &&
    preferences.city_or_area.trim().toLowerCase()===property.city.trim().toLowerCase())
  const sorted=[...rows].sort((a,b)=>Number(matchesPreference(b))-Number(matchesPreference(a)))
  return <>
    {preferences && <p className="text-sm text-muted">Requested location {preferences.city_or_area} · {preferences.bedrooms} bedrooms · {dollars(preferences.budget_cents)} monthly budget</p>}
    <Field label="Search verified properties"><input type="search" className="admin-input" maxLength={80} onChange={event=>setSearch(event.target.value.trim())} /></Field>
    <LoadState busy={listings.busy} error={listings.error} retry={listings.reload} />
    <Field label="Verified listing"><select className={selectClass} name="property" value={choice?.id ?? ''} required
      onChange={event=>setChoice(rows.find(row=>row.id===event.target.value) ?? null)}>
      <option value="">Select a property</option>
      {choice && !rows.some(row=>row.id===choice.id) && <option value={choice.id}>{choice.label}</option>}
      {sorted.map(row=><option key={row.id} value={row.id}>{row.label} · {row.city}{matchesPreference(row) ? ' · Matches stated preferences' : ''}</option>)}
    </select></Field>
    {choice && <Facts items={[
      ['Address',choice.address_line+', '+choice.city+', '+choice.region+' '+choice.postal_code],
      ['Property type',propertyTypes[choice.housing_type as keyof typeof propertyTypes]],['Bedrooms',choice.bedrooms],
      ['Monthly rent',dollars(choice.rent_cents)],['Security deposit',choice.deposit_cents===null ? 'Unavailable' : dollars(choice.deposit_cents)],
      ['Available from',choice.available_on ?? 'Confirm with landlord'],['Landlord',choice.landlord],
      ['Verification valid through',choice.valid_until ? dateTime(choice.valid_until) : 'Unavailable'],
    ]}/>}
  </>
}

export function InventoryPage({ kind }: { kind: 'landlords' | 'properties' | 'matches' }) {
  const [params] = useSearchParams()
  const caseId = params.get('case') ?? ''
  const page = useReleasePage()
  const [search, setSearch] = useState(() => params.get('query') ?? '')
  const [filter, setFilter] = useState('')
  const [edit, setEdit] = useState<Edit | null>(null)
  const [propertyEdit,setPropertyEdit] = useState<Property | 'new' | null>(null)
  const [view,setView] = useState<Property | null>(null)
  const [feedback,setFeedback] = useState<{id?:string; message:string} | null>(null)
  const [advanced,setAdvanced]=useState<Json>({})
  const [filterError,setFilterError]=useState('')
  const enhanced=kind==='properties' && propertyDirectoryEnabled
  const directory=useAdminQuery<Page<Property> & {counts:Record<string,number>},'property_directory'>('property_directory',{
    p_filters:{...(advanced as Record<string,Json>),query:search,state:filter},p_after:page.after,
  },enhanced)
  const related=useAdminQuery<{matches:{id:string;case_id:string;reference:string;state:string}[]},'property_directory'>('property_directory',
    {p_property:view?.id},enhanced && Boolean(view))
  const query = useAdminQuery<Page<Landlord | Property | Match>, 'inventory_list'>('inventory_list', {
    p_kind: kind, p_query: search || undefined, p_state: filter || undefined,
    p_case: kind === 'matches' && uuidPattern.test(caseId) ? caseId : undefined, p_after: page.after,
  },!enhanced)
  const cases = useAdminQuery<Page<CaseRow>, 'list_cases'>('list_cases', { p_limit: 50 }, kind === 'matches' && !uuidPattern.test(caseId))
  const title = { landlords: 'Landlords', properties: 'Properties', matches: 'Housing matches' }[kind]
  const filters = { landlords: ['active','inactive'], properties: enhanced ? ['candidate','verified','expired','review_required','unavailable'] : ['candidate','verified','unavailable'], matches: ['proposed','verified','presented','withdrawn'] }[kind]
  function addMatch() {
    setEdit({ title: 'Propose a housing match', action: 'match.create', id: null,
      payload: (f) => ({ caseId: uuidPattern.test(caseId) ? caseId : formText(f, 'case'), propertyId: formText(f, 'property'), rationale: formText(f, 'rationale') }),
      content: <>
        {!uuidPattern.test(caseId) && <Field label="Housing case"><select className={selectClass} name="case" defaultValue="" required><option value="">Select a case</option>
          {cases.data?.items.filter((row) => ['open','searching','matched'].includes(row.status)).map((row) => <option key={row.id} value={row.id}>{row.reference}</option>)}
        </select></Field>}
        <MatchPropertyPicker caseId={caseId} />
        <Field label="Private suitability rationale"><textarea className="admin-input" name="rationale" required maxLength={1000} /></Field>
      </>,
    })
  }
  function transition(row: Match, state: string) {
    setEdit({ title: state === 'presented' ? 'Present opportunity' : state === 'verified' ? 'Verify match' : 'Withdraw match',
      action: 'match.transition', id: row.id, payload: () => ({ state, expectedVersion: row.version }),
      content: <p className="text-sm text-muted">{row.label} · {row.reference}</p>,
    })
  }
  const visibleQuery=enhanced ? directory : query
  const rows = visibleQuery.data?.items ?? []
  const saved=(rows as Property[]).find(row=>row.id===feedback?.id)
  return <>
    <PageHeading title={title}>
      {kind === 'landlords' && <Button variant="navy" onClick={() => setEdit(landlordForm())}>Add landlord</Button>}
      {kind === 'properties' && <Button variant="navy" onClick={() => setPropertyEdit('new')}>Add property</Button>}
      {kind === 'matches' && <Button variant="navy" disabled={!uuidPattern.test(caseId) && !cases.data?.items.length} onClick={addMatch}>Propose match</Button>}
    </PageHeading>
    {directory.data?.counts && <div className="mb-4"><Panel><Facts items={[
      ['Total properties',directory.data.counts.total],['Verified and available',directory.data.counts.verified],
      ['Awaiting verification',directory.data.counts.candidate],['Expired verification',directory.data.counts.expired],
      ['Unavailable',directory.data.counts.unavailable],
    ]} /></Panel></div>}
    <div className="flex flex-wrap items-end gap-4">
      <SearchBox label={'Search ' + title.toLowerCase()} search={(value) => { page.reset(); setSearch(value) }} />
      <div className="mb-4"><Field label="Status"><select className={selectClass} value={filter} onChange={(event) => { page.reset(); setFilter(event.target.value) }}>
        <option value="">All statuses</option>{filters.map((value) => <option key={value} value={value}>{value}</option>)}
      </select></Field></div>
      {search && <div className="mb-4 text-sm">Search results for “{search}”&ensp;
        <Button variant="text" onClick={()=>{setSearch('');page.reset()}}>Clear search</Button>
      </div>}
    </div>
    {enhanced && <form className="mb-4 grid gap-3 sm:grid-cols-3 lg:grid-cols-6" onSubmit={event=>{
      event.preventDefault()
      const form=new FormData(event.currentTarget)
      setFilterError('')
      try{
        const min=formText(form,'min'),max=formText(form,'max')
        const minRent=min ? propertyCents(min,true) : null
        const maxRent=max ? propertyCents(max,true) : null
        if(minRent!==null && maxRent!==null && minRent>maxRent) throw new Error('Maximum rent must be at least the minimum.')
        setAdvanced({city:formText(form,'city'),region:formText(form,'region'),type:formText(form,'type'),
          bedrooms:formText(form,'beds')==='' ? null : Number(formText(form,'beds')),minRent,maxRent})
        page.reset()
      }catch(error){setFilterError(error instanceof Error ? error.message : 'Check the rent filters.')}
    }}>
      <Field label="City"><input className="admin-input" name="city" maxLength={100} /></Field>
      <Field label="State"><select className="admin-input" name="region"><option value="">All states</option>
        {propertyRegions.map(region=><option key={region}>{region}</option>)}</select></Field>
      <Field label="Property type"><select className="admin-input" name="type"><option value="">All types</option>
        {Object.entries(propertyTypes).map(([value,label])=><option key={value} value={value}>{label}</option>)}</select></Field>
      <Field label="Bedrooms"><input className="admin-input" name="beds" type="number" min={0} max={20} /></Field>
      <Field label="Minimum USD rent"><input className="admin-input" name="min" inputMode="decimal" /></Field>
      <Field label="Maximum USD rent"><input className="admin-input" name="max" inputMode="decimal" /></Field>
      <Button variant="outline" type="submit">Apply property filters</Button>
      {filterError && <p role="alert" className="text-sm text-error">{filterError}</p>}
    </form>}
    <LoadState busy={visibleQuery.busy} error={visibleQuery.error} retry={visibleQuery.reload} />
    {visibleQuery.data && <Panel>
      {kind === 'landlords' && <DataTable items={rows as Landlord[]} identify={(row) => row.id} empty="No landlords found." columns={[
        { label: 'Landlord', cell: (row) => row.display_name }, { label: 'Contact', cell: (row) => row.contact_name ?? '—' },
        { label: 'Email or phone', cell: (row) => [row.email, row.phone].filter(Boolean).join(' · ') || '—' },
        { label: 'Status', cell: (row) => <Badge status={row.state} /> },
        { label: 'Verification', cell: (row) => row.verified_at ? dateTime(row.verified_at) : 'Unverified' },
        { label: 'Actions', cell: (row) => <div className="flex gap-2">
          <Button variant="text" onClick={() => setEdit(landlordForm(row))}>Edit</Button>
          {row.state === 'active' && <Button variant="text" onClick={() => setEdit(verifyLandlord(row))}>Verify</Button>}
        </div> },
      ]} />}
      {kind === 'properties' && <DataTable items={rows as Property[]} identify={(row) => row.id} empty="No properties found." columns={[
        { label: 'Property', cell: (row) => <><Button variant="text" onClick={() => setView(row)}>{row.label}</Button><p className="text-muted">{row.landlord}</p></> },
        { label: 'Area', cell: (row) => row.city + ', ' + row.region }, { label: 'Monthly rent', cell: (row) => dollars(row.rent_cents) },
        { label: 'Availability', cell: (row) => <><Badge status={row.state === 'verified' && !row.eligible
          ? row.valid_until && Date.parse(row.valid_until)<=Date.now() ? 'expired' : 'review_required' : row.state} />{row.valid_until && <p className="mt-1 text-xs">{dateTime(row.valid_until)}</p>}</> },
        { label: 'Actions', cell: (row) => <div className="flex flex-wrap gap-2">
          <Button variant="text" onClick={() => setPropertyEdit(row)}>Edit</Button>
          <Button variant="text" onClick={() => setEdit(verifyProperty(row))}>{row.valid_until ? 'Reverify' : 'Verify'}</Button>
          {row.state !== 'unavailable' && <Button variant="text" onClick={() => setEdit({ title: 'Mark listing unavailable', action: 'property.withdraw', id: row.id,
            payload: () => ({ expectedVersion: row.version }), content: <p>{row.label}</p> })}>Mark unavailable</Button>}
        </div> },
      ]} />}
      {kind === 'matches' && <DataTable items={rows as Match[]} identify={(row) => row.id} empty="No housing matches found." columns={[
        { label: 'Case', cell: (row) => <RecordLink to={'/admin/cases/' + row.case_id}>{row.reference}</RecordLink> },
        { label: 'Opportunity', cell: (row) => <>{row.label} · {row.city}<p className="max-w-xs text-xs text-muted">{row.rationale}</p></> },
        { label: 'Status', cell: (row) => <Badge status={!row.eligible && ['verified','presented'].includes(row.state) ? 'stale' : row.state} /> },
        { label: 'Actions', cell: (row) => row.state !== 'withdrawn' && <div className="flex flex-wrap gap-2">
          {!row.eligible && <Button variant="text" onClick={() => transition(row, 'verified')}>Verify</Button>}
          {row.state === 'verified' && row.eligible && <Button variant="text" onClick={() => transition(row, 'presented')}>Present</Button>}
          {row.eligible && <Link className="action action-outline" to={'/admin/quotes?match=' + row.id + '&case=' + row.case_id}>Quote</Link>}
          <Button variant="text" onClick={() => transition(row, 'withdrawn')}>Withdraw</Button>
        </div> },
      ]} />}
      <ReleasePager page={page} cursor={visibleQuery.data.nextCursor} />
    </Panel>}
    {feedback && kind === 'properties' && <div className="my-3 text-sm" role="status">{feedback.message}
      {saved && <Button variant="text" onClick={()=>setView(saved)}>Open saved property</Button>}
    </div>}
    {view && <Panel title={view.label}>
      <Facts items={[
        ['Address',view.address_line+', '+view.city+', '+view.region+' '+view.postal_code],
        ['Type',view.housing_type.replaceAll('_',' ')],['Bedrooms',view.bedrooms===0 ? 'Studio' : view.bedrooms],
        ['Monthly rent',dollars(view.rent_cents)],['Security deposit',view.deposit_cents===null ? 'Unavailable' : dollars(view.deposit_cents)],
        ['Availability date',view.available_on ?? 'Unavailable'],['Verification valid through',view.valid_until ? dateTime(view.valid_until) : 'Unverified'],
        ['Landlord',<RecordLink key={view.landlord_id} to={'/admin/landlords?query='+encodeURIComponent(view.landlord)}>{view.landlord}</RecordLink>],
        ['Rental requirements',view.requirements_summary ?? 'Unavailable'],
      ]} />
      {enhanced && <div className="my-4"><h3 className="text-sm font-semibold">Associated housing matches</h3>
        <LoadState busy={related.busy} error={related.error} retry={related.reload} />
        {related.data?.matches.length ? <ul>{related.data.matches.map(match=><li key={match.id}>
          <RecordLink to={'/admin/matches?case='+match.case_id}>{match.reference}</RecordLink> · <Badge status={match.state} />
        </li>)}</ul> : related.data && <p className="text-sm">No associated matches in your case scope.</p>}
      </div>}
      <Button variant="outline" onClick={()=>setView(null)}>Close property details</Button>
    </Panel>}
    {propertyEdit && <PropertyEditor row={propertyEdit==='new' ? undefined : propertyEdit} onClose={()=>setPropertyEdit(null)} onDone={(id,label)=>{
      setFeedback({id,message:propertyEdit==='new' ? 'Property saved as a candidate. Verify availability before matching.' : 'Property updated. Verify availability again.'})
      setPropertyEdit(null);setSearch(label);setFilter('');setAdvanced({});page.reset();visibleQuery.reload()
    }} />}
    {edit && <CommandDialog {...edit} run={runReleaseCommand} format={edit.payload} onClose={() => setEdit(null)}
      onDone={() => { setEdit(null); page.reset(); visibleQuery.reload() }}>{edit.content}</CommandDialog>}
  </>
}
