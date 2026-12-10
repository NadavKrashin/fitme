// Refuses a deploy while wrangler.toml still holds a placeholder for the environment: a Worker deployed with a
// namespace that doesn't exist would serve requests and never write its usage totals. Run by npm before
// `npm run deploy:production` (predeploy:production). Usage: node check-deploy.mjs <environment>
import { readFileSync } from "node:fs";

const environment = process.argv[2];
const toml = readFileSync(new URL("./wrangler.toml", import.meta.url), "utf8");
const section = toml.split(/^\[env\./m).find((part) => part.startsWith(`${environment}]`)) ?? "";
const placeholders = section.match(/"PLACEHOLDER[^"]*"/g) ?? [];
if (placeholders.length > 0) {
  console.error(`Not deploying ${environment}: wrangler.toml still has ${placeholders.join(", ")}.`);
  console.error("Create the namespace it names, put its id in wrangler.toml, then deploy.");
  process.exit(1);
}
