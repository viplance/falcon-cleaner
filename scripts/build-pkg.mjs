import { execFileSync, spawn } from "node:child_process";
import { cp, mkdir, rm, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const root = resolve(__dirname, "..");

const localOnly = process.argv.includes("--skip-notarize");
const teamId = "W37L5728Y6";
const appIdentity = `Developer ID Application: Dzmitry Sharko (${teamId})`;
const installerIdentity = `Developer ID Installer: Dzmitry Sharko (${teamId})`;
const profile = process.env.NOTARY_PROFILE || "canary-notary";

function run(command, args) {
  return new Promise((resolvePromise, reject) => {
    const child = spawn(command, args, { cwd: root, stdio: "inherit" });
    child.on("exit", (code) => {
      if (code === 0) return resolvePromise();
      reject(new Error(`${command} ${args.join(" ")} failed with code ${code}`));
    });
    child.on("error", reject);
  });
}

function capture(command, args) {
  return execFileSync(command, args, { cwd: root, encoding: "utf8" }).trim();
}

const identities = capture("security", ["find-identity", "-v"]);
for (const name of [appIdentity, installerIdentity]) {
  if (!identities.includes(name)) {
    throw new Error(`Missing release certificate: ${name}`);
  }
}

if (!localOnly) {
  capture("xcrun", ["notarytool", "history", "--keychain-profile", profile, "--output-format", "json"]);
}

await run("xcodebuild", [
  "-project", join(root, "FalconCleaner.xcodeproj"),
  "-scheme", "FalconCleaner",
  "-configuration", "Release",
  "clean",
  "build",
  `SYMROOT=${join(root, "build")}`,
  `DEVELOPMENT_TEAM=${teamId}`,
  "CODE_SIGN_STYLE=Manual",
  `CODE_SIGN_IDENTITY=${appIdentity}`,
  "ENABLE_HARDENED_RUNTIME=YES",
]);

const builtApp = join(root, "build/Release/Falcon Cleaner.app");
const version = capture("plutil", ["-extract", "CFBundleShortVersionString", "raw", join(builtApp, "Contents/Info.plist")]);
if (!/^\d+\.\d+\.\d+$/.test(version)) {
  throw new Error(`Invalid release version: ${version}`);
}

const directory = join(root, "build/WebsitePackage");
const payload = join(directory, "payload");
const stagedApp = join(payload, "Falcon Cleaner.app");
const component = join(directory, "FalconCleaner-component.pkg");
const components = join(directory, "components.plist");
const distribution = join(directory, "distribution.xml");
const pkg = join(root, `build/FalconCleaner-${version}.pkg`);

await rm(directory, { recursive: true, force: true });
await mkdir(payload, { recursive: true });
await cp(builtApp, stagedApp, { recursive: true });
await run("xattr", ["-cr", stagedApp]);

const timestamp = localOnly ? "--timestamp=none" : "--timestamp";
await run("codesign", [
  "--force",
  "--sign", appIdentity,
  "--options", "runtime",
  timestamp,
  "--entitlements", join(root, "FalconCleaner/FalconCleaner.entitlements"),
  stagedApp,
]);
await run("codesign", ["--verify", "--deep", "--strict", stagedApp]);

const archs = capture("lipo", ["-archs", join(stagedApp, "Contents/MacOS/FalconCleaner")]);
if (archs !== "arm64") {
  throw new Error(`Expected an arm64-only binary, got "${archs}".`);
}

const entitlements = capture("codesign", ["-d", "--entitlements", "-", stagedApp]);
if (entitlements.includes("com.apple.security.get-task-allow")) {
  throw new Error("The website release must not contain get-task-allow debugging entitlements.");
}

await run("pkgbuild", ["--analyze", "--root", payload, components]);
await run("plutil", ["-replace", "0.BundleIsRelocatable", "-bool", "NO", components]);
await run("pkgbuild", [
  "--root", payload,
  "--component-plist", components,
  "--identifier", "enotix.FalconCleaner.pkg",
  "--version", version,
  "--install-location", "/Applications",
  component,
]);

await writeFile(
  distribution,
  `<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>Falcon Cleaner</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64" />
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true" />
  <volume-check><allowed-os-versions><os-version min="13.0" /></allowed-os-versions></volume-check>
  <choices-outline><line choice="default"><line choice="falcon-cleaner" /></line></choices-outline>
  <choice id="default" />
  <choice id="falcon-cleaner" visible="false"><pkg-ref id="enotix.FalconCleaner.pkg" /></choice>
  <pkg-ref id="enotix.FalconCleaner.pkg" version="${version}">FalconCleaner-component.pkg</pkg-ref>
</installer-gui-script>
`
);

await rm(pkg, { force: true });
await run("productbuild", [
  "--distribution", distribution,
  "--package-path", directory,
  "--sign", installerIdentity,
  timestamp,
  pkg,
]);
await run("pkgutil", ["--check-signature", pkg]);

if (!localOnly) {
  await run("xcrun", ["notarytool", "submit", pkg, "--keychain-profile", profile, "--wait"]);
  await run("xcrun", ["stapler", "staple", pkg]);
  await run("xcrun", ["stapler", "validate", pkg]);
  await run("spctl", ["--assess", "--type", "install", "--verbose=2", pkg]);
}

console.log(`${localOnly ? "Local signed package (not notarized)" : "Notarized website package"}: ${pkg}`);
