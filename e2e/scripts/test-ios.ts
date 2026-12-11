// Run XCTest on a disposable background simulator with an isolated Splash server.
import { execFileSync, spawn, type ChildProcess } from "node:child_process";
import { mkdirSync, mkdtempSync } from "node:fs";
import { join } from "node:path";
import { Backend } from "../support/backend.ts";
import { startIOSGateway } from "../support/ios-gateway.ts";
import { REPO_ROOT } from "../support/paths.ts";
import { World } from "../support/world.ts";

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
const requestedRuntime = process.env.SPLASH_IOS_RUNTIME;
const runtime = runtimes
  .filter((item) => item.isAvailable && item.identifier.startsWith("com.apple.CoreSimulator.SimRuntime.iOS-")
    && (!requestedRuntime || item.version === requestedRuntime))
  .sort((a, b) => b.version.localeCompare(a.version, "en", { numeric: true }))
  .find((item) => item.supportedDeviceTypes?.some((device) => device.productFamily === "iPhone"));
const deviceType = runtime?.supportedDeviceTypes.find((device) => device.productFamily === "iPhone");
if (!runtime || !deviceType) {
  throw new Error(requestedRuntime
    ? `iOS simulator runtime ${requestedRuntime} is unavailable`
    : "Install an iOS simulator runtime in Xcode before running just ios-test");
}

const results = join(REPO_ROOT, "target", "ios-test-results");
mkdirSync(results, { recursive: true });
const resultBundle = join(mkdtempSync(join(results, "run-")), "Splash.xcresult");
const world = new World({ agents: [], gh: false });
const project = world.folder("Calculator Demo", { "calculator.py": "print(2 + 3)\n" });
const backend = new Backend("web", world, [project]);
const tinyauth = process.env.SPLASH_IOS_TINYAUTH;
const gatewayWorld = tinyauth ? new World({ agents: [], gh: false }) : undefined;
let gateway: Awaited<ReturnType<typeof startIOSGateway>> | undefined;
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
  await backend.start();
  if (tinyauth && gatewayWorld) {
    const gatewayProject = gatewayWorld.folder("Gateway Calculator", { "calculator.py": "print(7 * 6)\n" });
    gateway = await startIOSGateway(tinyauth, gatewayWorld, gatewayProject);
  }
  if (!interrupted) {
    simulator = simctl("create", `Splash iOS E2E ${process.pid}`, deviceType.identifier, runtime.identifier);
    console.log(`Temporary iPhone simulator: ${simulator}\nTest results: ${resultBundle}`);
    if (gateway) {
      simctl("boot", simulator);
      // The trust store is usable while the simulator is still doing its
      // first-boot migrations. XCTest waits for the rest of the UI itself.
      const deadline = Date.now() + 60_000;
      for (;;) {
        try {
          execFileSync("xcrun", ["simctl", "keychain", simulator, "add-root-cert", gateway.certificate], {
            stdio: "pipe", timeout: 10_000,
          });
          break;
        } catch (error) {
          if (interrupted || Date.now() >= deadline) throw error;
          await new Promise((resolve) => setTimeout(resolve, 1000));
        }
      }
    }
    const result = await new Promise<number | null>((resolve, reject) => {
      const child = spawn("xcodebuild", [
        "-project", "ios/Splash.xcodeproj", "-scheme", "Splash",
        "-destination", `platform=iOS Simulator,id=${simulator}`,
        "-derivedDataPath", "target/ios", "-resultBundlePath", resultBundle,
        "-parallel-testing-enabled", "NO", "test",
      ], {
        cwd: REPO_ROOT,
        env: {
          ...process.env,
          ...gateway?.environment,
          TEST_RUNNER_SPLASH_IOS_URL: `http://localhost:${backend.port}/`,
          TEST_RUNNER_SPLASH_IOS_TOKEN: backend.token(),
        },
        stdio: "inherit",
      });
      xcodebuild = child;
      child.once("error", reject);
      child.once("close", resolve);
    });
    process.exitCode = result ?? 1;
  }
} finally {
  xcodebuild = undefined;
  try {
    if (simulator) {
      try {
        const deviceState = () => {
          const { devices } = JSON.parse(simctl("list", "devices", "--json")) as {
            devices: Record<string, { udid: string; state: string }[]>;
          };
          return devices[runtime.identifier]?.find((item) => item.udid === simulator)?.state;
        };
        const state = deviceState();
        if (state === "Booted" || state === "Booting") {
          try {
            simctl("shutdown", simulator);
          } catch (error) {
            if (deviceState() !== "Shutdown") throw error;
          }
        }
      } finally {
        simctl("delete", simulator);
      }
    }
  } finally {
    try {
      try {
        await gateway?.dispose();
      } finally {
        await backend.dispose();
      }
    } finally {
      gatewayWorld?.dispose();
      world.dispose();
      process.off("SIGINT", interrupt);
      process.off("SIGTERM", interrupt);
    }
  }
}
if (interrupted) process.exitCode = interrupted === "SIGINT" ? 130 : 143;
