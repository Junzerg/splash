// Run XCTest on a disposable background simulator.
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import { mkdirSync, mkdtempSync } from "node:fs";
import { join } from "node:path";
import { REPO_ROOT } from "../support/paths.ts";

type Runtime = {
  identifier: string;
  version: string;
  isAvailable: boolean;
  supportedDeviceTypes: { identifier: string; productFamily: string }[];
};

function simctl(...args: string[]) {
  return execFileSync("xcrun", ["simctl", ...args], { encoding: "utf8" }).trim();
}

const { runtimes } = JSON.parse(simctl("list", "runtimes", "--json")) as { runtimes: Runtime[] };
const runtime = runtimes
  .filter((item) => item.isAvailable && item.identifier.startsWith("com.apple.CoreSimulator.SimRuntime.iOS-"))
  .sort((a, b) => b.version.localeCompare(a.version, "en", { numeric: true }))
  .find((item) => item.supportedDeviceTypes?.some((device) => device.productFamily === "iPhone"));
const deviceType = runtime?.supportedDeviceTypes.find((device) => device.productFamily === "iPhone");
if (!runtime || !deviceType) throw new Error("Install an iOS simulator runtime in Xcode before running just ios-test");

const results = join(REPO_ROOT, "target", "ios-test-results");
mkdirSync(results, { recursive: true });
const resultBundle = join(mkdtempSync(join(results, "run-")), "Splash.xcresult");
let simulator: string | undefined;
let xcodebuild: ChildProcess | undefined;
let interrupted: NodeJS.Signals | undefined;

function interrupt(signal: NodeJS.Signals) {
  interrupted ??= signal;
  xcodebuild?.kill(signal);
}

process.on("SIGINT", interrupt);
process.on("SIGTERM", interrupt);

try {
  simulator = simctl("create", `Splash iOS E2E ${process.pid}`, deviceType.identifier, runtime.identifier);
  console.log(`Temporary iPhone simulator: ${simulator}\nTest results: ${resultBundle}`);
  const result = await new Promise<number | null>((resolve, reject) => {
    const child = spawn("xcodebuild", [
      "-project", "ios/Splash.xcodeproj", "-scheme", "Splash",
      "-destination", `platform=iOS Simulator,id=${simulator}`,
      "-derivedDataPath", "target/ios", "-resultBundlePath", resultBundle,
      "-parallel-testing-enabled", "NO", "test",
    ], { cwd: REPO_ROOT, stdio: "inherit" });
    xcodebuild = child;
    child.once("error", reject);
    child.once("close", resolve);
  });
  process.exitCode = result ?? 1;
} finally {
  xcodebuild = undefined;
  try {
    if (simulator) {
      try {
        const { devices } = JSON.parse(simctl("list", "devices", "--json")) as {
          devices: Record<string, { udid: string; state: string }[]>;
        };
        const device = devices[runtime.identifier]?.find((item) => item.udid === simulator);
        if (device && device.state !== "Shutdown") simctl("shutdown", simulator);
      } finally {
        simctl("delete", simulator);
      }
    }
  } finally {
    process.off("SIGINT", interrupt);
    process.off("SIGTERM", interrupt);
  }
}
if (interrupted) process.exitCode = interrupted === "SIGINT" ? 130 : 143;
