import { join } from "node:path";
import type { Frame, Page } from "@playwright/test";
import { REPO_ROOT } from "./paths.ts";
import { testId } from "./testid.ts";

export class HostShell {
  readonly page: Page;
  readonly origin: string;
  readonly hostPath: string;

  constructor(page: Page, origin: string, hostPath: string) {
    this.page = page;
    this.origin = origin;
    this.hostPath = hostPath;
  }

  get themeToggle() {
    return testId(this.page, "host-shell-theme");
  }

  get download() {
    return testId(this.page, "host-shell-download");
  }

  installer(page: Page) {
    return testId(page, "mini-download");
  }

  get reload() {
    return testId(this.page, "host-shell-reload");
  }

  get openDirect() {
    return testId(this.page, "host-shell-direct");
  }

  filesTab(host: Frame) {
    return testId(testId(host, "side-tabs"), "tab", { tab: "files" });
  }

  fileRow(host: Frame, path: string) {
    return testId(host, "file-tree-row", { path });
  }

  downloadFile(host: Frame, path: string) {
    return testId(this.fileRow(host, path), "workspace-download");
  }

  transcript(host: Frame) {
    return testId(host, "transcript");
  }

  reviewAllChanges(host: Frame) {
    return testId(host, "review-all-changes");
  }

  async open(subHash = "") {
    const directory = join(REPO_ROOT, "deploy", "host-shell");
    await this.page.route(new URL("hosts.json", this.origin).href, (route) =>
      route.fulfill({ json: [{ id: "mac", label: "Fixture host", path: this.hostPath }] }),
    );
    for (const [url, filename] of [["/", "index.html"], ["/shell.css", "shell.css"], ["/shell.js", "shell.js"]]) {
      await this.page.route(new URL(url, this.origin).href, (route) => route.fulfill({ path: join(directory, filename) }));
    }
    const [host] = await Promise.all([
      this.page.waitForEvent("framenavigated", (frame) => new URL(frame.url()).pathname === this.hostPath),
      this.page.goto(this.origin + (subHash ? `/#mac/${subHash.replace(/^#\/?/, "")}` : "/")),
    ]);
    return host;
  }
}
