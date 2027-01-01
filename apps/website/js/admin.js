// The admin page: show the sign-in form when the site is connected to its server, and run the panel.
import { startAdminPanel } from './admin-panel.js';
import { createApi } from './api.js';
import { config } from './config.js';
import { applyConfig } from './site.js';

if (applyConfig(document, config)) startAdminPanel(document, createApi(config));
