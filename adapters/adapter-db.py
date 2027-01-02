import json, os, sqlite3, sys, urllib.error, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent   # project folder
SCHEMA = ROOT / "db" / "database.sql"
DB = ROOT / "db" / "runbook_ops.db"  # change if your .db file has another name
LIMIT = 10

def get(path):
    headers = {"User-Agent": "RunbookOps"}
    if os.getenv("GITHUB_TOKEN"):               # only for private repos
        headers["Authorization"] = "Bearer " + os.environ["GITHUB_TOKEN"]
    req = urllib.request.Request("https://api.github.com/repos/" + path, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as res:
        return json.load(res)

def main(url, incident):
    owner, name = url.split("github.com/")[-1].strip("/").split("/")[:2]
    repo = f"{owner}/{name.removesuffix('.git')}"

    con = sqlite3.connect(DB)
    con.executescript(SCHEMA.read_text(encoding="utf-8"))  # creates missing tables only

    with con:   # saves everything together, or nothing if there is an error
        if incident == "test":
            incident_id = con.execute(
                "INSERT INTO incidents (source, alert_text, started_at) "
                "VALUES ('manual', 'Adapter test', strftime('%Y-%m-%dT%H:%M:%SZ','now'))").lastrowid
        else:
            row = con.execute("SELECT id FROM incidents WHERE id = ?", (incident,)).fetchone()
            if not row:
                sys.exit(f"No incident with id {incident}")
            incident_id = row[0]

        con.execute("INSERT OR IGNORE INTO integrations (kind, name) VALUES ('github', ?)", (repo,))
        integration_id = con.execute(
            "SELECT id FROM integrations WHERE kind='github' AND name=?", (repo,)).fetchone()[0]

        added = 0
        for item in get(f"{repo}/commits?per_page={LIMIT}"):
            sha, commit = item["sha"], item["commit"]
            if con.execute("SELECT 1 FROM evidence WHERE incident_id=? AND source='github' "
                           "AND type='commit' AND external_id=?", (incident_id, sha)).fetchone():
                continue
            detail = get(f"{repo}/commits/{sha}")
            content = commit["message"]
            for f in detail.get("files", []):
                content += f"\n\nFile: {f['filename']} ({f['status']})\n{f.get('patch', '')}"
            con.execute(
                "INSERT INTO evidence (incident_id, integration_id, source, type, external_id, "
                "url, author, content, occurred_at, raw) "
                "VALUES (?, ?, 'github', 'commit', ?, ?, ?, ?, ?, ?)",
                (incident_id, integration_id, sha, item["html_url"], commit["author"]["name"],
                 content, commit["committer"]["date"], json.dumps(detail)))
            added += 1

        con.execute("UPDATE integrations SET last_synced_at = strftime('%Y-%m-%dT%H:%M:%SZ','now') "
                    "WHERE id = ?", (integration_id,))
    con.close()
    print(f"Added {added} commits to incident {incident_id}")

if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: python adapter-db.py GITHUB_URL INCIDENT_ID (or the word test)")
    try:
        main(sys.argv[1], sys.argv[2])
    except urllib.error.HTTPError as e:
        sys.exit(f"GitHub error {e.code}: {e.reason}")