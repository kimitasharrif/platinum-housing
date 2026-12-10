# Platinum Housing Solutions

Platinum Housing Solutions helps US renters navigate screening, rental opportunity matching, and rental application assistance. The landlord or property owner makes the rental decision.

The React/Vite homepage runs in demo mode without environment configuration. Production Supabase carries the four core migrations. Housing inventory, billing and the customer portal are covered by three additional migrations pending production promotion. The release tracker records local and hosted verification separately. Public live screening stays disabled until hosted acceptance.

## Start here

- [Documentation index](docs/README.md)
- [Repository audit and architecture](docs/architecture/SYSTEM-ARCHITECTURE.md)
- [Release tracker and evidence](docs/releases/IMPLEMENTATION-TRACKER.md)
- [Next milestone and delivery order](docs/releases/RELEASE-1.0.0.md)
- [Contributing](CONTRIBUTING.md) and [engineering instructions](AGENTS.md)
- [Security and private reporting](SECURITY.md)

From the repository root:

```powershell
Set-Location frontend
npm ci
npm run dev
```

Run `npm run lint`, `npm exec -- tsc -b`, and `npm run build` from the same directory. See the [frontend README](frontend/README.md) for the demo and its image assets. The owner retains the decision on project licensing.
