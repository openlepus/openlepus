import { resolve } from "node:path";

// Build tools and tests run from the repository root.
export function buildPath(...parts) {
  return resolve(process.env.OPENLEPUS_BUILD_DIR || "_build", ...parts);
}
