"""Index names and timing from the installed DD2 motion banks for clip-level browsing."""
from hashlib import sha256
import json
from pathlib import Path
import re
import struct
import subprocess
from tempfile import NamedTemporaryFile
from threading import Lock, Thread


PAGE_SIZE = 40
CATALOG_VERSION = 1
BANK_GROUP = re.compile(r"/((?:ch|wp)[0-9]+)(?:/|_)", re.I)


class DD2ClipCatalog:
    def __init__(self, library):
        self.library = library
        self.banks = {asset.path: (index, asset.vocation, self.group(asset.path))
                      for index, asset in enumerate(library.catalog)
                      if asset.game == "DD2" and asset.kind == "animation"}
        self.cache = library.cache / "dd2-clips.json"
        self.lock = Lock()
        self.entries = []
        self.scanned = self.missing = self.unreadable = 0
        self.started = self.complete = False
        self.error = ""

    @staticmethod
    def group(path):
        match = BANK_GROUP.search(path)
        return match[1].upper() if match else "Other resources"

    def revision(self):
        sources = []
        for path in self.library.pak_tools.game_pak_paths(self.library.args.dd2):
            stat = path.stat()
            sources.append((str(path), stat.st_size, stat.st_mtime_ns))
        return sha256(json.dumps([CATALOG_VERSION, sources, sorted(self.banks)]).encode("utf-8")).hexdigest()

    def build(self):
        try:
            revision = self.revision()
            try:
                cached = json.loads(self.cache.read_text(encoding="utf-8"))
                if cached["revision"] == revision:
                    with self.lock:
                        self.entries = cached["entries"]
                        self.scanned = len(self.banks)
                        self.missing = cached["missing"]
                        self.unreadable = cached["unreadable"]
                    return
            except (OSError, ValueError, KeyError):
                pass

            args = self.library.args
            decoder = Path(__file__).with_name("viewer_native_motion.py")
            command = [str(args.python315), "-B", str(decoder), str(args.reasy), "-", "catalog-stream", ""]
            archives = list(reversed(self.library.paks))
            with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL) as worker:
                try:
                    for resource in self.banks:
                        missing = unreadable = False
                        clips = []
                        try:
                            data = next((data for archive in archives if (data := archive.read(resource))), None)
                            if data is None:
                                missing = True
                            else:
                                worker.stdin.write(struct.pack("<Q", len(data)))
                                worker.stdin.write(data)
                                worker.stdin.flush()
                                reply = worker.stdout.readline()
                                if not reply:
                                    raise RuntimeError("The DD2 motion catalog decoder stopped.")
                                result = json.loads(reply)
                                unreadable = "error" in result
                                clips = [dict(row, resource=resource) for row in result.get("clips", [])
                                         if row["kind"] != "empty"]
                        except (BrokenPipeError, json.JSONDecodeError):
                            raise RuntimeError("The DD2 motion catalog decoder could not return clip metadata.") from None
                        except (OSError, ValueError, KeyError, IndexError, struct.error):
                            unreadable = True
                        with self.lock:
                            self.entries.extend(clips)
                            self.scanned += 1
                            self.missing += missing
                            self.unreadable += unreadable
                finally:
                    worker.stdin.close()
            try:
                with NamedTemporaryFile(mode="w", encoding="utf-8", dir=self.cache.parent, delete=False) as output:
                    pending = Path(output.name)
                    json.dump({"revision": revision, "entries": self.entries, "missing": self.missing,
                               "unreadable": self.unreadable}, output, separators=(",", ":"))
                pending.replace(self.cache)
            except OSError:
                if "pending" in locals():
                    pending.unlink(missing_ok=True)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            with self.lock:
                self.error = str(error)
        finally:
            with self.lock:
                self.complete = True

    def search(self, query, vocation, bank, availability, sort, page):
        with self.lock:
            if not self.started:
                self.started = True
                Thread(target=self.build, name="dd2-clip-catalog", daemon=True).start()
            entries = self.entries.copy()
            stats = {"scanned": self.scanned, "banks": len(self.banks), "missing": self.missing,
                     "unreadable": self.unreadable, "complete": self.complete, "error": self.error}
        words = query.casefold().split()
        rows = []
        for clip in entries:
            resource = clip["resource"]
            if resource not in self.banks:
                continue
            asset, job, group = self.banks[resource]
            if vocation and job != vocation or bank and group != bank:
                continue
            if availability and bool(clip["key"]) != (availability == "playable"):
                continue
            if not all(word in f"{clip['name']} {resource} {job}".casefold() for word in words):
                continue
            rows.append((clip, asset, job, group))

        def display_name(row):
            name = row[0]["name"]
            identifier, _, suffix = name.partition(" · ")
            return (suffix if identifier.isdecimal() and suffix else name).casefold()

        if sort == "resource":
            rows.sort(key=lambda row: (row[0]["resource"].casefold(), display_name(row)))
        elif sort in {"longest", "shortest"}:
            direction = -1 if sort == "longest" else 1
            rows.sort(key=lambda row: (row[0]["duration"] is None, direction * (row[0]["duration"] or 0),
                                       display_name(row), row[0]["resource"]))
        else:
            rows.sort(key=lambda row: (display_name(row), row[0]["resource"]), reverse=sort == "name-desc")

        page_rows = [dict(clip, item=self.library.catalog_item(asset), vocation=job, bank=group)
                     for clip, asset, job, group in rows[page * PAGE_SIZE:(page + 1) * PAGE_SIZE]]
        return {**stats, "total": len(rows), "pageSize": PAGE_SIZE, "items": page_rows,
                "vocations": sorted({job for _, job, _ in self.banks.values() if job}),
                "groups": sorted({group for _, _, group in self.banks.values()})}
