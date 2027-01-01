// account-approve
// The vendor approves an account request in the website's admin panel (apps/website/admin.html).
// The panel posts { requestId } with the admin's own Supabase session as the bearer token. The
// function asks the database whether that account is a platform admin and the request is still
// waiting (app.account_request_to_approve, under the caller's JWT), creates the sign-in with a
// temporary password, books the approval (app.record_account_approval) and answers
//   { email, temporaryPassword }
// once. The password is stored nowhere and logged nowhere; the vendor passes it on, and the dentist
// signs in with it in the app and sets the clinic up there. The function creates no clinic.
// Errors are { error: not_signed_in | not_allowed | not_waiting | account_exists | rejected | failed }.
// verify_jwt is off for this function (config.toml): the browser's preflight carries no token, and
// the caller is checked here either way. Logs carry ids and error codes only.
// Environment: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (platform).

import {
  type AccountMaker,
  approvalError,
  approveAccountRequest,
  CORS_HEADERS,
  isAccountExistsError,
  temporaryPassword,
} from '../_shared/account_approval.ts';
import { userClient } from '../_shared/dantai_auth.ts';
import { serviceClient } from '../_shared/supabase.ts';

/** The sign-in service's admin API, through the service-role client. */
function accountMaker(service: ReturnType<typeof serviceClient>): AccountMaker {
  return {
    async create(email, password) {
      // email_confirm: the vendor has accepted this address, and no confirmation mail is sent.
      const { data, error } = await service.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
      });
      if (error) {
        if (isAccountExistsError(error)) return { ok: false, reason: 'exists' };
        console.error('account-approve createUser failed', error.status ?? '', error.code ?? '');
        return { ok: false, reason: 'failed' };
      }
      if (!data.user?.id) {
        console.error('account-approve createUser returned no account');
        return { ok: false, reason: 'failed' };
      }
      return { ok: true, userId: data.user.id };
    },
    async remove(userId) {
      const { error } = await service.auth.admin.deleteUser(userId);
      if (error) console.error('account-approve deleteUser failed', error.status ?? '', userId);
      return !error;
    },
  };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS_HEADERS });
  if (req.method !== 'POST') return approvalError('rejected', 405);
  const bearer = req.headers.get('authorization') ?? '';
  if (!bearer.startsWith('Bearer ') || bearer.length < 20) {
    return approvalError('not_signed_in', 401);
  }

  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return approvalError('rejected', 400);
  }
  const requestId = (body as Record<string, unknown> | null)?.requestId;

  const service = serviceClient();
  return await approveAccountRequest(
    {
      caller: userClient(req),
      service,
      accounts: accountMaker(service),
      password: temporaryPassword,
    },
    requestId,
  );
});
