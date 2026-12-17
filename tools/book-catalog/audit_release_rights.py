"""Read-only evidence checks; never converts declarations into legal approval."""
import csv
import hashlib
import json
from pathlib import Path
import zipfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "docs/book-catalog/catalog-us-123-f2.json"
OUT = ROOT / "docs/book-catalog/release-review-2026-12-16"


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def review(book):
    checks, issues = {}, []
    metadata = json.loads((ROOT / book["metadata_file"]).read_text())
    for label, record in [("epub", metadata["file"]), ("cover", metadata["cover"]),
                          ("source_archive", {"path": book["source_archive"],
                                              "sha256": book["source_archive_sha256"]})]:
        path = ROOT / record["path"]
        checks[label + "_sha"] = path.is_file() and sha(path) == record["sha256"]
    license_path = ROOT / book["rights"]["license_file"]
    license_text = license_path.read_text()
    checks["license_archived"] = bool(license_text.strip())
    if book["source"] == "Standard Ebooks":
        with zipfile.ZipFile(ROOT / book["source_archive"]) as archive:
            licenses = [p for p in archive.namelist() if p.count("/") == 1 and p.endswith("/LICENSE.md")]
            checks["pinned_license_matches"] = len(licenses) == 1 and archive.read(licenses[0]).decode().strip() == license_text.strip()
        checks["publisher_US_declaration"] = "United States" in license_text and "CC0" in license_text
    else:
        issues.append("PG source: independently review retained trademark/license and paid-service distribution")
    with zipfile.ZipFile(ROOT / metadata["file"]["path"]) as archive:
        notes = [p for p in archive.namelist() if p.endswith("publication-notes.xhtml")]
        checks["notes_present"] = len(notes) == 1
        text = archive.read(notes[0]).decode() if notes else ""
        checks["source_link_in_notes"] = metadata["source"]["url"] in text
        checks["license_link_in_notes"] = ("creativecommons.org/publicdomain/zero/1.0" in text
                                         if book["source"] == "Standard Ebooks" else "gutenberg.org" in text)
        root = ET.fromstring(archive.read("META-INF/container.xml"))
        opf_path = next(e.attrib["full-path"] for e in root.iter() if e.tag.endswith("rootfile"))
        opf = ET.fromstring(archive.read(opf_path))
        checks["title_matches"] = any(e.text == book["title"] for e in opf.iter() if e.tag.endswith("}title"))
    issues += [name for name, passed in checks.items() if not passed]
    return dict(id=book["id"], title=book["title"], source=book["source"],
                source_url=book["source_url"], commit=book.get("source_commit"),
                checks=checks, issues=issues,
                result="publisher_evidence_checks_passed_US_only" if not issues else "manual_review_required",
                release_approved=False)


def main():
    books = json.loads(SOURCE.read_text())["books"]
    rows = [review(b) for b in books]
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "evidence.json").write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n")
    with (OUT / "evidence.csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["id", "title", "source", "result", "issues", "source_url"])
        writer.writerows([r["id"], r["title"], r["source"], r["result"], "; ".join(r["issues"]), r["source_url"]] for r in rows)
    print(json.dumps({"books": len(rows), "evidence_checks_passed": sum(not r["issues"] for r in rows),
                      "manual_review": [r["title"] for r in rows if r["issues"]],
                      "approved_for_release": 0}))


if __name__ == "__main__":
    main()
