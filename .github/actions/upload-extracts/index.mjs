// See action.yml.
import { readdirSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const lib = path.join(process.env.RUNNER_TEMP, "artifact-client", "node_modules", "@actions", "artifact", "lib", "artifact.js");
const { DefaultArtifactClient } = await import(pathToFileURL(lib).href);
const client = new DefaultArtifactClient();

const dir = path.resolve(process.env["INPUT_DIR"]);
const retentionDays = Number(process.env["INPUT_RETENTION-DAYS"] || "1");

for (const id of readdirSync(dir).sort()) {
  const root = path.join(dir, id);
  const pbf = path.join(root, `${id}.osm.pbf`);
  const poly = path.join(root, `${id}.poly`);
  // Extracts are already compressed; zipping them again only costs time.
  const extract = await client.uploadArtifact(`extract-${id}`, [pbf, poly], root, { retentionDays, compressionLevel: 0 });
  await client.uploadArtifact(`poly-${id}`, [poly], root, { retentionDays });
  console.log(`extract-${id}: ${extract.size} bytes`);
}
