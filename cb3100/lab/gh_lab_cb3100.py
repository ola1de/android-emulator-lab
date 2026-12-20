#!/usr/bin/env python3
"""Drive ola1de/android-emulator-lab for the Dell Chromebook 3100 (cb3100) lab.

Adapted from ~/workspace/s26-port/laptop/test/gh_lab.py (PC S26 builder).
Distinct namespace: this driver only writes under cb3100/ and
.github/workflows/cb3100-lab.yml. It refuses any other push path so it can
never overwrite the PC builder's s26/ files or s26-laptop-test workflow.

Auth: custom.github PAT via dynamic_credentials surrogate (see
~/workspace/custom-connectors/custom.github/CONNECTOR.md). No credential is
ever printed, logged, or stored by this script.

Subcommands:
  test                              harmless read: repo metadata + workflow list
  runs [n]                          list recent workflow runs (all workflows)
  ls <repo-path>                    list a repo directory (read-only)
  push <local> <repo-path>          push one file (cb3100/ or cb3100-lab.yml only)
  dispatch [k=v ...]                dispatch cb3100-lab workflow with inputs
  status <run_id>                   one run's status/conclusion/jobs
  artifacts <run_id> <dest-dir>     download all artifacts of a run
  logs <run_id> <dest-file>         download first job's log
  push-harness                      push lab-test.sh + LAB-PLAN.md + this driver,
                                    then the workflow LAST (order matters:
                                    GitHub only registers a workflow once its
                                    file lands, and a dispatch before the
                                    scripts exist would fail)
"""
import base64
import json
import pathlib
import sys
import urllib.error
import urllib.request

sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")
from dynamic_credentials import add_surrogate_to_request

REPO = "ola1de/android-emulator-lab"
WORKFLOW = "cb3100-lab.yml"
LAB_DIR = pathlib.Path(__file__).resolve().parent
ALLOWED_PUSH_PREFIXES = ("cb3100/",)
ALLOWED_PUSH_EXACT = {
    ".github/workflows/cb3100-lab.yml",
    ".github/workflows/cb3100-tab-bundle.yml",
}


class Redir(Exception):
    def __init__(self, loc):
        self.loc = loc


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise Redir(headers.get("Location"))


def api(method, path, body=None, raw=None, ctype=None, host="api.github.com"):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(f"https://{host}{path}", data=data, method=method)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("X-GitHub-Api-Version", "2022-11-28")
    if ctype:
        req.add_header("Content-Type", ctype)
    elif data:
        req.add_header("Content-Type", "application/json")
    add_surrogate_to_request(req, "custom.github", allowed_hosts=[host])
    try:
        with urllib.request.build_opener(NoRedirect()).open(req, timeout=300) as r:
            b = r.read()
            return r.status, (json.loads(b.decode()) if b else {}), r.headers
    except urllib.error.HTTPError as e:
        b = e.read()
        try:
            return e.code, json.loads(b.decode()), e.headers
        except Exception:
            return e.code, {"message": b[:500].decode(errors="replace")}, e.headers


def fetch_signed(loc, dest):
    req = urllib.request.Request(loc)
    with urllib.request.urlopen(req, timeout=900) as resp, open(dest, "wb") as f:
        while True:
            c = resp.read(8 * 1024 * 1024)
            if not c:
                break
            f.write(c)
    print("downloaded", dest)


def download(url_path, dest):
    try:
        s, r, h = api("GET", url_path)
        loc = h.get("Location")
        if not loc:
            raise SystemExit(f"download: status {s} no Location: {r}")
        fetch_signed(loc, dest)
    except Redir as e:
        fetch_signed(e.loc, dest)


def push_file(local, repo_path):
    if repo_path not in ALLOWED_PUSH_EXACT and not repo_path.startswith(ALLOWED_PUSH_PREFIXES):
        raise SystemExit(
            f"REFUSED: {repo_path} is outside the cb3100 namespace "
            f"(allowed: cb3100/* and .github/workflows/cb3100-lab.yml). "
            f"This guard protects the PC builder's s26/ files."
        )
    s, r, _ = api("GET", f"/repos/{REPO}/contents/{repo_path}")
    body = {
        "message": f"cb3100: {repo_path}",
        "content": base64.b64encode(pathlib.Path(local).read_bytes()).decode(),
    }
    if s == 200:
        body["sha"] = r["sha"]
    s, r, _ = api("PUT", f"/repos/{REPO}/contents/{repo_path}", body)
    sha = r.get("commit", {}).get("sha") or r.get("message")
    print("push", s, repo_path, sha)
    if s not in (200, 201):
        raise SystemExit(f"push failed for {repo_path}: {s} {r.get('message')}")
    return s


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    cmd = sys.argv[1]

    if cmd == "test":
        s, r, _ = api("GET", f"/repos/{REPO}")
        print("repo", s, r.get("full_name"), "private=", r.get("private"),
              "default_branch=", r.get("default_branch"))
        if s != 200:
            raise SystemExit(f"repo read failed: {s} {r.get('message')}")
        s, r, _ = api("GET", f"/repos/{REPO}/actions/workflows?per_page=50")
        print("workflows", s)
        for w in r.get("workflows", []):
            print(" ", w["id"], w["name"], w["path"], w["state"])

    elif cmd == "runs":
        n = sys.argv[2] if len(sys.argv) > 2 else "15"
        s, r, _ = api("GET", f"/repos/{REPO}/actions/runs?per_page={n}")
        if s != 200:
            raise SystemExit(f"runs failed: {s} {r.get('message')}")
        for run in r.get("workflow_runs", []):
            print(run["id"], run["name"], run["status"], run["conclusion"], run["created_at"])

    elif cmd == "ls":
        path = sys.argv[2].strip("/")
        s, r, _ = api("GET", f"/repos/{REPO}/contents/{path}")
        print("ls", s, path)
        if s == 404:
            print(" (does not exist yet)")
            return
        if s != 200:
            raise SystemExit(f"ls failed: {s} {r.get('message')}")
        if isinstance(r, dict):
            print(" ", r.get("type"), r.get("path"), r.get("size"))
        else:
            for item in r:
                print(" ", item["type"], item["path"], item.get("size", ""))

    elif cmd == "push":
        push_file(sys.argv[2], sys.argv[3])

    elif cmd == "push-harness":
        # Scripts first, workflow LAST.
        push_file(str(LAB_DIR / "lab-test.sh"), "cb3100/lab/lab-test.sh")
        push_file(str(LAB_DIR / "LAB-PLAN.md"), "cb3100/lab/LAB-PLAN.md")
        push_file(str(LAB_DIR / "gh_lab_cb3100.py"), "cb3100/lab/gh_lab_cb3100.py")
        push_file(str(LAB_DIR / "cb3100-lab.yml"), ".github/workflows/cb3100-lab.yml")
        print("harness pushed (workflow last)")

    elif cmd == "dispatch":
        inputs = dict(a.split("=", 1) for a in sys.argv[2:])
        s, r, _ = api("POST", f"/repos/{REPO}/actions/workflows/{WORKFLOW}/dispatches",
                      {"ref": "main", "inputs": inputs})
        print("dispatch", s, r.get("message", "ok"), inputs)
        if s not in (200, 201, 204):
            raise SystemExit(f"dispatch failed: {s} {r}")

    elif cmd == "dispatch-wf":
        wf = sys.argv[2]
        if wf not in ("cb3100-lab.yml", "cb3100-tab-bundle.yml"):
            raise SystemExit(f"dispatch-wf refused: {wf} is outside the cb3100 namespace")
        inputs = dict(a.split("=", 1) for a in sys.argv[3:])
        s, r, _ = api("POST", f"/repos/{REPO}/actions/workflows/{wf}/dispatches",
                      {"ref": "main", "inputs": inputs})
        print("dispatch-wf", s, wf, r.get("message", "ok"), inputs)
        if s not in (200, 201, 204):
            raise SystemExit(f"dispatch-wf failed: {s} {r}")

    elif cmd == "status":
        run_id = sys.argv[2]
        s, r, _ = api("GET", f"/repos/{REPO}/actions/runs/{run_id}")
        print("run", s, r.get("id"), r.get("name"), r.get("status"),
              r.get("conclusion"), r.get("created_at"), r.get("html_url"))
        s, r, _ = api("GET", f"/repos/{REPO}/actions/runs/{run_id}/jobs")
        for j in r.get("jobs", []):
            print(" job", j["id"], j["name"], j["status"], j["conclusion"])
            for st in j.get("steps", []):
                print("   step", st["number"], st["name"], st["status"], st["conclusion"])

    elif cmd == "artifacts":
        run_id, dest = sys.argv[2], pathlib.Path(sys.argv[3])
        dest.mkdir(parents=True, exist_ok=True)
        s, r, _ = api("GET", f"/repos/{REPO}/actions/runs/{run_id}/artifacts")
        if s != 200:
            raise SystemExit(f"artifacts failed: {s} {r.get('message')}")
        for a in r.get("artifacts", []):
            print("artifact", a["id"], a["name"], a["size_in_bytes"])
            download(f"/repos/{REPO}/actions/artifacts/{a['id']}/zip",
                     str(dest / f"{a['name']}.zip"))

    elif cmd == "logs":
        run_id, dest = sys.argv[2], sys.argv[3]
        s, r, _ = api("GET", f"/repos/{REPO}/actions/runs/{run_id}/jobs")
        if s != 200 or not r.get("jobs"):
            raise SystemExit(f"logs: no jobs: {s} {r.get('message')}")
        jid = r["jobs"][0]["id"]
        req = urllib.request.Request(
            f"https://api.github.com/repos/{REPO}/actions/jobs/{jid}/logs")
        req.add_header("Accept", "application/vnd.github+json")
        add_surrogate_to_request(req, "custom.github", allowed_hosts=["api.github.com"])
        try:
            urllib.request.build_opener(NoRedirect()).open(req, timeout=60)
            raise SystemExit("logs: expected redirect, got none")
        except Redir as e:
            data = urllib.request.urlopen(e.loc, timeout=180).read().decode(errors="replace")
            pathlib.Path(dest).write_text(data)
            print("log lines", len(data.splitlines()), "->", dest)

    else:
        raise SystemExit(f"unknown command: {cmd}\n{__doc__}")


if __name__ == "__main__":
    main()
