#!/usr/bin/env node
// npx heydot             install or update
// npx heydot uninstall   remove it
import { execSync } from "node:child_process";

if (process.platform !== "darwin") {
  console.error("Heydot is a macOS app.");
  process.exit(1);
}
const script = process.argv[2] === "uninstall" ? "uninstall.sh" : "install.sh";
try {
  execSync(`set -o pipefail; curl -fsSL https://raw.githubusercontent.com/aadilkadiwal/heydot/main/${script} | bash`,
           { stdio: "inherit", shell: "/bin/bash" });
} catch (err) {
  process.exit(err.status || 1);
}
