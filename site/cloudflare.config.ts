import { defineConfig } from "cf/config";

export default defineConfig({
	worker: {
		name: "openbean-site",
		compatibilityDate: "2026-12-28",
		assets: {
			notFoundHandling: "404-page",
		},
		domains: [
			"openbean.app",
			"www.openbean.app",
		],
	},
});
