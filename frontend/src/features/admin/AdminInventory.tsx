import { useState } from 'react'
import type { ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import type { Json } from '../../types/database.types'
import { runReleaseCommand, useAdminQuery, useReleasePage, uuidPattern } from './admin-data'
import type { CaseRow, Page } from './admin-data'
import { dateTime, dollars, formText, usdCents } from './admin-format'
import { Field, ReleasePager, SearchBox } from './AdminReleaseUi'
import { Badge, CommandDialog, DataTable, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'

type Landlord = { id: string; display_name: string; contact_name: string | null; email: string | null; phone: string | null; state: string; version: number; verified_at: string | null }
type Property = { id: string; label: string; landlord_id: string; landlord: string; housing_type: string; address_line: string; city: string; region: string
  postal_code: string; bedrooms: number; rent_cents: number; deposit_cents: number | null; available_on: string | null
  requirements_summary: string | null; source_url: string | null; state: string; version: number; valid_until: string | null; eligible: boolean }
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
    content: <Field label="Verification reference"><input name="evidence" className="admin-input" required maxLength={160} /></Field>,
  }
}

function propertyForm(row: Property | undefined, landlords: Landlord[]): Edit {
  return { title: row ? 'Edit property' : 'Add property', action: 'property.save', id: row?.id ?? null,
    payload: (f) => ({ landlordId: formText(f, 'landlord'), label: formText(f, 'label'), housingType: formText(f, 'type'),
      address: formText(f, 'address'), city: formText(f, 'city'), region: formText(f, 'region'), postalCode: formText(f, 'postal'),
      bedrooms: Number(formText(f, 'bedrooms')), rentCents: usdCents(formText(f, 'rent')),
      depositCents: formText(f, 'deposit') ? usdCents(formText(f, 'deposit')) : null, availableOn: formText(f, 'available') || null,
      requirements: formText(f, 'requirements'), sourceUrl: formText(f, 'source'), expectedVersion: row?.version }),
    content: <>
      {row?.eligible && <p className="text-sm text-muted">Editing the listing requires a fresh availability verification.</p>}
      <Field label="Landlord"><select name="landlord" className={selectClass} required defaultValue={row?.landlord_id ?? ''}>
        <option value="">Select a landlord</option>
        {row && !landlords.some((landlord) => landlord.id === row.landlord_id) && <option value={row.landlord_id}>{row.landlord}</option>}
        {landlords.map((landlord) => <option value={landlord.id} key={landlord.id}>{landlord.display_name}</option>)}
      </select></Field>
      <Field label="Listing name"><input name="label" className="admin-input" defaultValue={row?.label} maxLength={120} required /></Field>
      <Field label="Housing type"><select name="type" className={selectClass} defaultValue={row?.housing_type ?? 'apartment'}>
        <option value="apartment">Apartment</option><option value="single_family">Single-family home</option><option value="townhome">Townhome</option><option value="other">Other</option>
      </select></Field>
      <Field label="Street address"><input name="address" className="admin-input" defaultValue={row?.address_line} maxLength={180} required /></Field>
      <div className="grid grid-cols-2 gap-3">
        <Field label="City"><input name="city" className="admin-input" defaultValue={row?.city} maxLength={100} required /></Field>
        <Field label="State code"><input name="region" className="admin-input" defaultValue={row?.region} pattern="[A-Za-z]{2}" required /></Field>
        <Field label="ZIP code"><input name="postal" className="admin-input" defaultValue={row?.postal_code} pattern="[0-9]{5}(-[0-9]{4})?" required /></Field>
        <Field label="Bedrooms"><input name="bedrooms" type="number" className="admin-input" defaultValue={row?.bedrooms} min={0} max={20} required /></Field>
        <Field label="Monthly rent in USD"><input name="rent" type="number" step=".01" min=".01" max="1000000" className="admin-input" defaultValue={row && row.rent_cents / 100} required /></Field>
        <Field label="Deposit in USD"><input name="deposit" type="number" step=".01" min="0" max="1000000" className="admin-input" defaultValue={row?.deposit_cents == null ? '' : row.deposit_cents / 100} /></Field>
      </div>
      <Field label="Available from"><input name="available" type="date" className="admin-input" defaultValue={row?.available_on ?? ''} /></Field>
      <Field label="Listing source URL"><input name="source" type="url" className="admin-input" defaultValue={row?.source_url ?? ''} maxLength={500} /></Field>
      <Field label="Listing requirements"><textarea name="requirements" className="admin-input" defaultValue={row?.requirements_summary ?? ''} maxLength={1000} /></Field>
    </>,
  }
}

function verifyProperty(row: Property): Edit {
  return { title: 'Verify listing availability', action: 'property.verify', id: row.id,
    payload: (f) => ({ expectedVersion: row.version, evidence: formText(f, 'evidence'), validUntil: new Date(formText(f, 'expires')).toISOString() }),
    content: <>
      <Field label="Verification reference"><input name="evidence" className="admin-input" required maxLength={160} /></Field>
      <Field label="Availability verification expires"><input name="expires" type="datetime-local" className="admin-input" required /></Field>
    </>,
  }
}

export function InventoryPage({ kind }: { kind: 'landlords' | 'properties' | 'matches' }) {
  const [params] = useSearchParams()
  const caseId = params.get('case') ?? ''
  const page = useReleasePage()
  const [search, setSearch] = useState('')
  const [filter, setFilter] = useState('')
  const [edit, setEdit] = useState<Edit | null>(null)
  const query = useAdminQuery<Page<Landlord | Property | Match>, 'inventory_list'>('inventory_list', {
    p_kind: kind, p_query: search || undefined, p_state: filter || undefined,
    p_case: kind === 'matches' && uuidPattern.test(caseId) ? caseId : undefined, p_after: page.after,
  })
  const landlords = useAdminQuery<Page<Landlord>, 'inventory_list'>('inventory_list', { p_kind: 'landlords', p_state: 'active', p_limit: 50 }, kind === 'properties')
  const properties = useAdminQuery<Page<Property>, 'inventory_list'>('inventory_list', { p_kind: 'properties', p_state: 'verified', p_limit: 50 }, kind === 'matches')
  const cases = useAdminQuery<Page<CaseRow>, 'list_cases'>('list_cases', { p_limit: 50 }, kind === 'matches' && !uuidPattern.test(caseId))
  const title = { landlords: 'Landlords', properties: 'Properties', matches: 'Housing matches' }[kind]
  const filters = { landlords: ['active','inactive'], properties: ['candidate','verified','unavailable'], matches: ['proposed','verified','presented','withdrawn'] }[kind]
  function addMatch() {
    setEdit({ title: 'Propose a housing match', action: 'match.create', id: null,
      payload: (f) => ({ caseId: uuidPattern.test(caseId) ? caseId : formText(f, 'case'), propertyId: formText(f, 'property'), rationale: formText(f, 'rationale') }),
      content: <>
        {!uuidPattern.test(caseId) && <Field label="Housing case"><select className={selectClass} name="case" defaultValue="" required><option value="">Select a case</option>
          {cases.data?.items.filter((row) => ['open','searching','matched'].includes(row.status)).map((row) => <option key={row.id} value={row.id}>{row.reference}</option>)}
        </select></Field>}
        <Field label="Verified listing"><select className={selectClass} name="property" defaultValue="" required><option value="">Select a property</option>
          {properties.data?.items.filter((row) => row.eligible).map((row) => <option key={row.id} value={row.id}>{row.label} · {row.city}</option>)}
        </select></Field>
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
  const rows = query.data?.items ?? []
  return <>
    <PageHeading title={title}>
      {kind === 'landlords' && <Button variant="navy" onClick={() => setEdit(landlordForm())}>Add landlord</Button>}
      {kind === 'properties' && <Button variant="navy" disabled={!landlords.data?.items.length} onClick={() => setEdit(propertyForm(undefined, landlords.data?.items ?? []))}>Add property</Button>}
      {kind === 'matches' && <Button variant="navy" disabled={!properties.data?.items.some((row) => row.eligible) || (!uuidPattern.test(caseId) && !cases.data?.items.length)} onClick={addMatch}>Propose match</Button>}
    </PageHeading>
    <div className="flex flex-wrap items-end gap-4">
      <SearchBox label={'Search ' + title.toLowerCase()} search={(value) => { page.reset(); setSearch(value) }} />
      <div className="mb-4"><Field label="Status"><select className={selectClass} value={filter} onChange={(event) => { page.reset(); setFilter(event.target.value) }}>
        <option value="">All statuses</option>{filters.map((value) => <option key={value} value={value}>{value}</option>)}
      </select></Field></div>
    </div>
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {kind === 'properties' && landlords.data?.items.length === 0 && <p className="mb-4 text-sm"><RecordLink to="/admin/landlords">Add an active landlord</RecordLink> to register a property.</p>}
    {kind === 'matches' && properties.data && !properties.data.items.some((row) => row.eligible) && <p className="mb-4 text-sm"><RecordLink to="/admin/properties">Verify a property</RecordLink> before proposing a match.</p>}
    {query.data && <Panel>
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
        { label: 'Property', cell: (row) => <>{row.label}<p className="text-muted">{row.landlord}</p></> },
        { label: 'Area', cell: (row) => row.city + ', ' + row.region }, { label: 'Monthly rent', cell: (row) => dollars(row.rent_cents) },
        { label: 'Availability', cell: (row) => <><Badge status={row.state === 'verified' && !row.eligible ? 'stale' : row.state} />{row.valid_until && <p className="mt-1 text-xs">{dateTime(row.valid_until)}</p>}</> },
        { label: 'Actions', cell: (row) => <div className="flex flex-wrap gap-2">
          <Button variant="text" onClick={() => setEdit(propertyForm(row, landlords.data?.items ?? []))}>Edit</Button>
          <Button variant="text" onClick={() => setEdit(verifyProperty(row))}>Verify</Button>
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
      <ReleasePager page={page} cursor={query.data.nextCursor} />
    </Panel>}
    {edit && <CommandDialog {...edit} run={runReleaseCommand} format={edit.payload} onClose={() => setEdit(null)}
      onDone={() => { setEdit(null); page.reset(); query.reload() }}>{edit.content}</CommandDialog>}
  </>
}
