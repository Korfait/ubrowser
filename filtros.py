import re, urllib.request

U = "https://raw.githubusercontent.com/uBlockOrigin/uAssets/master/filters/"
urls = [U + n + ".txt" for n in ("filters", "privacy", "badware", "quick-fixes", "unbreak")]
urls += ["https://easylist.to/easylist/easylist.txt",
         "https://easylist.to/easylist/easyprivacy.txt",
         "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"]

block, allow, hide, unhide = set(), set(), set(), set()
net = re.compile(r"^(@@)?\|\|([a-z0-9.-]+)\^(\$(third-party|3p))?$")
for url in urls:
    try:
        text = urllib.request.urlopen(url, timeout=60).read().decode("utf-8", "ignore")
    except Exception as e:
        print("No se pudo bajar", url, e)
        continue
    for line in text.splitlines():
        line = line.strip()
        m = net.match(line)
        if line.startswith("0.0.0.0 "):
            h = line.split()[1]
            if h != "0.0.0.0":
                block.add(h)
        elif m:
            (allow if m.group(1) else block).add(m.group(2))
        elif not line.startswith("!") and ("##" in line or "#@#" in line):
            sep = "#@#" if "#@#" in line else "##"
            doms, sel = line.split(sep, 1)
            if sel.startswith(("+js", "^")) or any(x in sel for x in ("{", "}", ":has-text", ":style", ":xpath", ":upward", ":remove", ":matches-", ":-abp", ":contains", ":watch-attr", ":min-text", ":others")):
                continue
            if sep == "#@#":
                unhide.add(sel)
                continue
            for d in doms.split(","):
                if not d.startswith("~") and "*" not in d:
                    hide.add((d, sel))

assert block, "lista vacia"
with open("app/src/main/assets/blocklist.txt", "w") as f:
    f.write("\n".join(sorted(block - allow)))
with open("app/src/main/assets/cosmetic.txt", "w") as f:
    f.write("\n".join(d + "\t" + s for d, s in sorted(hide) if s not in unhide))
print(len(block - allow), "dominios,", len(hide), "reglas de ocultar")
