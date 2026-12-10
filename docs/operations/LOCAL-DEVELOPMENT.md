# Local development

Current supported commands from the repository root in PowerShell:

```powershell
Set-Location C:\apps\platinum-housing\frontend
npm ci
npm run lint
npm exec -- tsc -b
npm run build
npm run dev
```

Run `npm run preview` separately after building to exercise static output. Lint, typecheck and build passed on Node 24.22.3 and npm 11.19.1 using existing installed dependencies in the audited milestone. Review [tracker evidence](../releases/IMPLEMENTATION-TRACKER.md) for executed commands. Do not infer that dependency reinstall or hosted deployment occurred.

From the root, `npm run test:edge` runs isolated handler tests. The integration suite requires the disposable [local Supabase stack](SUPABASE-SETUP.md) and installed frontend dependencies. It runs concurrent screening intake, an intake handler with a synthetic CAPTCHA result plus actual database persistence, real local Auth and MFA, and password recovery through local Mailpit.

```powershell
$local = npm run --silent supabase -- status -o env 2>$null
if ($LASTEXITCODE -ne 0) { throw "Start the disposable local stack" }
$env:PHS_LOCAL_TEST_URL = 'http://127.0.0.1:54321'
$secret = $local | Where-Object { $_ -match '^SECRET_KEY=' } | Select-Object -First 1
$publishable = $local | Where-Object { $_ -match '^PUBLISHABLE_KEY=' } | Select-Object -First 1
if (-not $secret -or -not $publishable) { throw "Local Supabase keys are unavailable" }
$env:PHS_LOCAL_TEST_KEY = ($secret -split '=', 2)[1].Trim('"')
$env:PHS_LOCAL_TEST_PUBLISHABLE_KEY = ($publishable -split '=', 2)[1].Trim('"')
npm run test:integration
```

Use synthetic records only. The integration suite targets loopback and uses the named local database Docker container for test staff provisioning. It leaves some synthetic records. Run `npm run supabase -- db reset --local` on the disposable stack before rerunning the database suite, which expects a clean seed. Keep privileged values out of terminal captures and commits. See [environment configuration](ENVIRONMENT-VARIABLES.md).
