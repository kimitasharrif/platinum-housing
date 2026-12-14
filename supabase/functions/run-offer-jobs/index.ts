import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { createHash, timingSafeEqual } from 'node:crypto'

const url = Deno.env.get('SUPABASE_URL')
const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
const secret = Deno.env.get('PHS_OFFER_JOB_SECRET') ?? ''
const enabled = Deno.env.get('PHS_OFFER_JOBS_ENABLED') === 'true'
const client = enabled && url && key && secret.length >= 32
  ? createClient(url,key,{ auth: { autoRefreshToken: false, persistSession: false } }) : null
const digest = (input: string) => createHash('sha256').update(input).digest()
const expected = digest('Bearer ' + secret)

Deno.serve(async request => {
  if (!client) return new Response(null,{status:503})
  if (request.method!=='POST') return new Response(null,{status:405})
  if (!timingSafeEqual(expected,digest(request.headers.get('Authorization') ?? '')))
    return new Response(null,{status:403})
  const { data,error } = await client.rpc('run_service_offer_jobs',{p_limit:10})
  return Response.json({ processed: error ? 0 : data },{status:error ? 503 : 200,headers:{'Cache-Control':'no-store'}})
})
