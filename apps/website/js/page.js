// For pages with nothing of their own to run (the privacy notice): apply the site's settings.
import { config } from './config.js';
import { applyConfig } from './site.js';

applyConfig(document, config);
