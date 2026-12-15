export const propertyRegions = 'AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY'.split(' ')
export const propertyTypes = { apartment: 'Apartment', single_family: 'Single-family home', townhome: 'Townhome', other: 'Other' }

export function propertyCents(value: string, deposit = false) {
  const normalized = value.trim().replace(/^\./,'0.')
  if (!/^\d{1,7}(\.\d{1,2})?$/.test(normalized)) throw new Error(deposit
    ? 'Enter a security deposit in USD with at most two decimal places.'
    : 'Enter monthly rent in USD with at most two decimal places.')
  const [whole,fraction=''] = normalized.split('.')
  const cents = Number(whole)*100+Number(fraction.padEnd(2,'0'))
  if (cents>100000000 || (!deposit && cents===0)) throw new Error(deposit
    ? 'Security deposit must be between $0 and $1,000,000.'
    : 'Monthly rent must be between $0.01 and $1,000,000.')
  return cents
}

export function propertyPayload(form: FormData, version?: number) {
  const read=(field: string) => String(form.get(field) ?? '').trim()
  const unit=read('unit')
  const street=read('address')
  const address=street+(unit ? ', Unit '+unit : '')
  const region=read('region')
  const postalCode=read('postal')
  const sourceUrl=read('source')
  if (!read('label') || !street || !read('city') || address.length>180)
    throw new Error('Enter a property name, city, and street address. Street and unit must fit within 180 characters.')
  if (!propertyRegions.includes(region)) throw new Error('Choose a supported state or the District of Columbia.')
  if (!/^\d{5}(?:-\d{4})?$/.test(postalCode)) throw new Error('Enter a five-digit ZIP code or ZIP+4.')
  if (!/^\d{1,2}$/.test(read('bedrooms')) || Number(read('bedrooms'))>20)
    throw new Error('Enter 0 to 20 bedrooms. Studio is 0.')
  if (!read('landlord')) throw new Error('Select or register a landlord.')
  if (!Object.hasOwn(propertyTypes,read('type'))) throw new Error('Choose a supported property type.')
  if (sourceUrl) {
    let url: URL
    try {url=new URL(sourceUrl)} catch {throw new Error('Enter a valid HTTPS listing URL.')}
    if (url.protocol!=='https:' || url.username || url.password || !/^https:\/\/[^\s@]+$/.test(sourceUrl))
      throw new Error('Enter an HTTPS listing URL without credentials.')
  }
  const available=read('available')
  if (available && (!/^\d{4}-\d{2}-\d{2}$/.test(available) || Number.isNaN(Date.parse(available))
    || new Date(available).toISOString().slice(0,10)!==available))
    throw new Error('Choose a valid availability date.')
  return {
    landlordId:read('landlord'),label:read('label'),housingType:read('type'),address,city:read('city'),region,postalCode,
    bedrooms:Number(read('bedrooms')),rentCents:propertyCents(read('rent')),
    depositCents:read('deposit') ? propertyCents(read('deposit'),true) : null,availableOn:available || null,
    requirements:read('requirements'),sourceUrl,expectedVersion:version,
  }
}
