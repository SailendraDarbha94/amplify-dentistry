// The home page: show the request form when the site is connected to its server, and run it.
// Without this file the page is what it was before there was a form: "coming soon".
import { createApi } from './api.js';
import { config } from './config.js';
import { wireRequestForm } from './request-form.js';
import { applyConfig } from './site.js';

if (applyConfig(document, config)) wireRequestForm(document, createApi(config));
