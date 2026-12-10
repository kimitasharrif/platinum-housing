# Authentication

Use Supabase Auth. Public screening is anonymous. An authorized admin prepares a customer invitation on an existing record. The invite workflow validates a verified identity and current pending invitation, then creates the profile if absent and binds the expected Auth UUID to the customer in one transaction. Existing Auth accounts need verified ownership and explicit binding. An email address in screening can never act as a login credential or a claim to past cases.

For first staff bootstrap, the project owner approves a named account and establishes the Auth identity through the Supabase administrative channel. A reviewed, operator-only database command or function grants the initial role to the verified UUID and appends an audit event. Exercise and audit the procedure in preview before first production use. Enroll TOTP MFA, verify `aal2` for every staff operation, and keep the bootstrap channel out of public registration and ordinary staff endpoints. Subsequent staff grants require the delegated privilege, AAL2, and cannot remove the final active supervisor.

Use exact callback and recovery origins, short-lived one-use links, neutral recovery responses, and local application paths for post-login redirects. Separate login, recovery, invite, MFA enrollment and challenge screens. Sign out and clear customer data caches on expiry or user changes. On revocation, check live role membership even for an unexpired token. Keep browser session storage limited to SDK-managed session state with CSP and no third-party script access. Document recovery and authenticator loss with the owner. See [Supabase MFA](https://supabase.com/docs/guides/auth/auth-mfa) and [RLS](AUTHORIZATION-AND-RLS.md).

## Administrator activation in this increment

1. The owner creates or invites the named staff member through Supabase Auth and verifies their email. Keep public signup disabled while customer invitations are outside this increment.
2. From the approved project's administrator SQL session, the operator calls `select ops.provision_staff('<verified-auth-user-uuid>'::uuid, 'super_admin', '<staff display name>', true);` for the first supervisor. Use `admin` for subsequent operations accounts. The SQL procedure checks verified Auth identity, preserves the final supervisor and audits the grant. Use `false` to revoke a specific role. Never send bootstrap credentials through the app or use shared passwords.
3. Staff sign in at `/admin/login`, enroll TOTP, and verify a code before using protected endpoints. Configure `https://<approved-origin>/admin/reset-password` as an exact redirect and use an approved Auth sender. Recovery links use PKCE and should be opened in the browser where recovery was requested.

For production bootstrap, confirm the actual Auth User UUID in the approved project before granting the role. A staff display name does not identify an Auth account. The production smoke test exercises real password sign-in, verifies the dashboard RPC is denied at AAL1, then verifies the same account can access it after TOTP at AAL2. Confirm the account’s role in the database and verify anonymous dashboard access is refused.

## Customer portal activation

An AAL2 supervisor opens the provisional customer profile, selects **Prepare portal invitation**, and enters the UUID of the independently verified Auth account. The scoped call pairs the verified account with that specific customer and displays a 24-hour invitation link. Operators may also use `ops.prepare_customer_invitation(customer_uuid,auth_user_uuid)`. Deliver the resulting link through the approved customer channel. The claim checks the verified account and recorded destination. Reused, expired and wrong-account invitations are rejected. Browser acceptance delivers synthetic invitations through local Mailpit. Hosted invitation delivery requires owner approval of the channel.

## Production acceptance

- The owner confirms Sharrif Kimita's verified Auth UUID in `pidxyvgyetusvseioupp`. With that authorization, execute `select ops.provision_staff('<verified-auth-user-uuid>'::uuid,'super_admin','Sharrif Kimita',true);` in the production operator session. Verify the exact profile and role without retrieving credentials.
- Verify the approved HTTPS Site URL, exact `/admin/reset-password`, `/portal/reset-password` and `/portal/accept-invite` redirects, and approved Auth sender. Public signup reported enabled and anonymous sign-ins disabled on December 10. An authorized operator must approve hosted configuration changes.
- Have the authorized staff member sign in, enroll TOTP, verify access with AAL2, sign out and exercise password recovery in the requesting browser. Check AAL1 denial separately. Verify immediate revocation on a second authorized staff account and retain the final-supervisor safeguard. [Supabase MFA](https://supabase.com/docs/guides/auth/auth-mfa)
