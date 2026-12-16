import { housingTypeLabels, expressStages } from '../../lib/express-housing'
import type { ExpressCustomerReview } from '../../lib/express-housing'
import { useAdminAuth } from './admin-auth-context'
import { useAdminQuery } from './admin-data'
import { dateTime, dollars, statusLabel } from './admin-format'
import { ExpressScreeningPanel } from './ExpressHousing'
import { Facts, LoadState, Panel, RecordLink } from './AdminUi'

export function ExpressCustomerMore({ review }: { review: ExpressCustomerReview }) {
  return <details className="mt-2 rounded-panel bg-cream px-3 py-2">
    <summary className="cursor-pointer text-sm font-semibold text-navy">More</summary>
    <div className="mt-3">
      <Facts items={[
        ['Screening',<RecordLink key={review.screening_id} to={`/admin/screening/${review.screening_id}`}>{review.reference}</RecordLink>],
        ['Original housing type',housingTypeLabels[review.housing_type??'']??'Unspecified'],['Bedrooms',review.bedrooms],
        ['Preferred area',[review.city_or_area,review.region].filter(Boolean).join(', ')],['Monthly rental budget',dollars(review.budget_cents)],
        ['Move-in timeframe',review.move_timeframe ? statusLabel(review.move_timeframe) : null],['Desired move-in date',review.desired_move_on],
        ['Previous evictions',review.prior_evictions?'Yes':'No'],['Verifiable income',review.verifiable_income?'Yes':'No'],
        ['Funds for deposit and move-in',review.funds_status ? statusLabel(review.funds_status) : null],['Screening notes',review.notes],
        ...review.services.map(service => [service.kind==='base'?'Base service':'Additional service',service.label] as [string,string]),
        ['Original fee',review.original_cents==null?null:dollars(review.original_cents)],
        ['Discount',review.discount_cents==null?null:dollars(review.discount_cents)],['Discount reason',review.discount_reason],
        ['Discount entered by',review.discount_entered_by],['Discount applied',review.discount_published_at ? dateTime(review.discount_published_at) : null],
        ['Final service fee',review.total_cents==null?null:dollars(review.total_cents)],
        ['Amount paid',review.quote_id?dollars(review.verified_cents):null],
        ['Outstanding balance',review.total_cents==null?null:dollars(Math.max(0,review.total_cents-review.verified_cents))],
        ['Service selection reason',review.service_override_reason],['Invitation',statusLabel(review.invitation)],
        ['Service availability',expressStages[review.availability]],
        ['Decision recorded',review.availability_confirmed_at?dateTime(review.availability_confirmed_at):null],
        ['Decision recorded by',review.availability_checked_by],['Offer expiration',review.expires_at?dateTime(review.expires_at):null],
      ]}/>
    </div>
  </details>
}

export function ExpressCustomerRecord({ customer }: { customer: string }) {
  const {access} = useAdminAuth()
  const canReview = ['screening.review','cases.manage','quotes.manage']
    .every(permission=>access?.permissions.includes(permission))
  const query = useAdminQuery<ExpressCustomerReview|null,'express_customer_management'>('express_customer_management',{p_customer:customer})
  const review = query.data
  return <div id="service-approval" className="min-w-0 scroll-mt-24">
    {(query.busy || query.error || !review || !canReview) && <Panel title="Housing and service price">
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {query.data===null && <p>No scoped screening is available for this customer.</p>}
      {review && !canReview && <ExpressCustomerMore review={review} />}
    </Panel>}
    {review && canReview && <>
      <ExpressScreeningPanel screening={{id:review.screening_id, version:review.screening_version,
        status:review.screening_status, customer:{id:customer}}} refresh={query.reload} />
      <ExpressCustomerMore review={review} />
    </>}
  </div>
}
