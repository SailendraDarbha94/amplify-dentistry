// What every page does once it knows whether the site is connected to its server (js/config.js):
// show the parts that need it, hide their stand-ins, and fill in our contact address.
// Pages mark those parts in the HTML:
//   data-requests-open     shown only when requests can be sent (hidden in the HTML)
//   data-requests-closed   shown until then
//   data-contact-email     a link that becomes a mailto: link to our contact address

import { isConfigured } from './api.js';

export function applyConfig(root, config) {
  const open = isConfigured(config);
  for (const el of root.querySelectorAll('[data-requests-open]')) el.hidden = !open;
  for (const el of root.querySelectorAll('[data-requests-closed]')) el.hidden = open;
  if (config.contactEmail) {
    for (const el of root.querySelectorAll('[data-contact-email]')) {
      el.textContent = config.contactEmail;
      el.setAttribute('href', `mailto:${config.contactEmail}`);
    }
  }
  return open;
}
