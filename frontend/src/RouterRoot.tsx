import { Suspense, lazy } from 'react'
import { BrowserRouter, Link, Route, Routes } from 'react-router-dom'
import App from './App'
import { PrivacyPolicyPage } from './features/privacy/PrivacyPolicyPage'

const AdminRoutes = lazy(() => import('./features/admin/AdminRoutes'))
const PortalRoutes = lazy(() => import('./features/portal/PortalRoutes'))

export function RouterRoot() {
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/" element={<App />} />
        <Route path="/privacy-policy" element={<PrivacyPolicyPage />} />
        <Route path="/admin/*" element={<Suspense fallback={<p className="p-8" role="status">Loading administration…</p>}><AdminRoutes /></Suspense>} />
        <Route path="/portal/*" element={<Suspense fallback={<p className="p-8" role="status">Loading customer portal…</p>}><PortalRoutes /></Suspense>} />
        <Route path="*" element={<main className="shell py-20"><h1 className="section-title">Page not found</h1><Link to="/" className="action action-navy mt-6">Return home</Link></main>} />
      </Routes>
    </BrowserRouter>
  )
}
