// Where the site finds the server, and how a visitor reaches us. Empty here on purpose: the values
// are written into the built copy of this file when the site is built (tool/build.mjs, from the
// host's environment variables), so that no address or key lives in the repository. While they are
// empty the request form stays hidden and the admin panel says it is not connected.
export const config = Object.freeze({
  supabaseUrl: '',
  supabaseKey: '',
  contactEmail: '',
});
