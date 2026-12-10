import { useEffect } from 'react'
import { Link } from 'react-router-dom'
import { siteConfig } from '../../config/site.config'

const sections = [
  {
    id: 'information', title: 'Information we collect',
    paragraphs: [
      'When live screening is available, we ask for your name, preferred contact method, email address or phone number, and answers about your rental search. These include previous evictions, whether you can verify income, your budget, bedroom count, preferred location, move timing, and whether you have funds for move-in costs. You may also provide optional housing preferences and additional information.',
      'If you receive an invitation to the customer portal, we process your account details, screening and case history, and records of any quotations, invoices, and payments associated with your case. Payment records may include an amount, date, status, and receipt reference.',
      'Please leave Social Security numbers, security answers, bank or card credentials, bank statements, and pay stubs out of this website and its forms.',
    ],
  },
  {
    id: 'use', title: 'How we use your information',
    paragraphs: [
      'Our team reviews inquiries, contacts you about your request, coordinates housing assistance, and manages any related case or billing. Staff review screening answers manually. The landlord or property owner makes the final rental decision.',
      'When you submit an inquiry, we record the privacy notice version you acknowledged. The intake service uses Cloudflare Turnstile to check for automated submissions. Vercel uses the connection IP address to create a protected fingerprint for the intake service. We use protected fingerprints of the connection and contact details to limit repeated requests. Our hosting providers can also process technical connection data for security and operation.',
    ],
  },
  {
    id: 'access', title: 'Who can access your information',
    paragraphs: [
      'Authorized staff can access the records they need for their work. Vercel hosts this website, Supabase provides database and authentication services, and Cloudflare provides the screening security check. These services process information to operate and protect the website.',
      'If your case proceeds to a rental application, the housing team will identify the landlord or other authorized recipient and the information needed for that step before you provide it.',
    ],
  },
  {
    id: 'retention', title: 'How long we keep records',
    paragraphs: [
      'Retention depends on why information was collected. Screening and case records support follow-up and case administration. Billing and audit records can be needed for accounting, disputes, security, or legal obligations. The business will confirm its retention schedule before live intake opens.',
    ],
  },
] as const

export function PrivacyPolicyPage() {
  useEffect(() => {
    const previous = document.title
    document.title = 'Privacy Policy | Platinum Housing Solutions'
    return () => { document.title = previous }
  }, [])

  return <div className="min-h-dvh bg-cream text-ink">
    <a className="skip-link" href="#privacy-main">Skip to content</a>
    <header className="border-b border-line bg-white">
      <div className="shell flex flex-wrap items-center justify-between gap-4 py-5">
        <Link to="/"><img src="/brand/logo-primary.svg" width="205" height="45" alt="Platinum Housing Solutions" /></Link>
        <Link to="/" className="text-sm font-semibold text-navy underline underline-offset-4">Return to website</Link>
      </div>
    </header>
    <main id="privacy-main" tabIndex={-1} className="shell py-10 sm:py-16">
      <article className="mx-auto max-w-3xl rounded-panel border border-line bg-white p-6 sm:p-10">
        <h1 className="section-title">Privacy policy</h1>
        <p className="mt-3 text-sm font-semibold text-muted">Version 1.0.0 · Draft pending business owner approval</p>
        <p className="mt-5 leading-relaxed">This notice explains how Platinum Housing Solutions handles information for its website, housing screening, and customer portal.</p>
        {sections.map(({ id, title, paragraphs }) => <section key={id} aria-labelledby={id} className="mt-8 border-t border-line pt-6">
          <h2 id={id} className="font-heading text-xl font-bold text-navy">{title}</h2>
          {paragraphs.map((paragraph) => <p key={paragraph} className="mt-3 leading-relaxed">{paragraph}</p>)}
        </section>)}
        <section aria-labelledby="privacy-requests" className="mt-8 border-t border-line pt-6">
          <h2 id="privacy-requests" className="font-heading text-xl font-bold text-navy">Privacy questions and requests</h2>
          <p className="mt-3 leading-relaxed">You may ask about your information or request access, correction, or deletion where applicable. The team may need to verify your identity before acting on a request.</p>
          <p className="mt-3"><a className="font-semibold text-navy underline underline-offset-4" href={'mailto:' + siteConfig.privacyEmail}>{siteConfig.privacyEmail}</a></p>
          <p className="mt-3 leading-relaxed">Describe your request briefly and leave identity documents and financial records out of the email.</p>
        </section>
      </article>
    </main>
  </div>
}
