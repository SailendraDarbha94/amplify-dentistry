// What the request form checks before it sends anything. The server checks the same again
// (request_account in supabase/migrations/0023_account_requests.sql) and is the one that decides;
// these rules only let the form say what is wrong without a round trip.

/** An address in lower case, plain enough for the sign-in service. Mirrors the SQL check. */
export const EMAIL_SHAPE = /^[a-z0-9._%+-]{1,64}@[a-z0-9-]{1,63}(\.[a-z0-9-]{1,63})+$/;

export const CLINIC_NAME_MIN = 2;
export const CLINIC_NAME_MAX = 120;

/** As the server stores it: no spaces around, lower case. */
export function cleanEmail(value) {
  return String(value ?? '').trim().toLowerCase();
}

/** As the server stores it: runs of spaces made one, none around. */
export function cleanClinicName(value) {
  return String(value ?? '').replace(/\s+/g, ' ').trim();
}

/**
 * Checks what was typed. Returns the cleaned values and, for each field that is wrong, the
 * sentence to show under it.
 */
export function checkRequest({ email, clinicName }) {
  const cleanedEmail = cleanEmail(email);
  const cleanedName = cleanClinicName(clinicName);
  const errors = {};

  if (!cleanedEmail) {
    errors.email = 'Enter your email address.';
  } else if (cleanedEmail.length > 254 || !EMAIL_SHAPE.test(cleanedEmail)) {
    errors.email = 'That does not look like an email address.';
  }

  // Counted in characters as the server counts them, so that a name in Telugu or Hindi is not
  // measured in the units JavaScript strings are made of.
  const length = [...cleanedName].length;
  if (!cleanedName) {
    errors.clinicName = 'Enter the name of your clinic.';
  } else if (length < CLINIC_NAME_MIN || length > CLINIC_NAME_MAX) {
    errors.clinicName = `Use ${CLINIC_NAME_MIN} to ${CLINIC_NAME_MAX} characters.`;
  } else if (/[\u0000-\u001f\u007f-\u009f]/.test(cleanedName)) {
    errors.clinicName = 'Use letters, numbers and ordinary punctuation only.';
  }

  return {
    ok: Object.keys(errors).length === 0,
    email: cleanedEmail,
    clinicName: cleanedName,
    errors,
  };
}
