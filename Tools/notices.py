"""Collect license files for dependencies compiled into the macOS Go helper."""
import json, pathlib, subprocess
def go(*args):
    return subprocess.check_output(["go", *args],cwd="Engine",text=True)
roots = {"Go standard library": pathlib.Path(go("env","GOROOT").strip())}
for line in go("list","-deps","-f","{{if .Module}}{{.Module.Path}} {{.Module.Version}} {{.Module.Dir}}{{end}}",".").splitlines():
    if not line: continue
    name, version, directory = line.split(" ",2)
    if version: roots[name+" "+version] = pathlib.Path(directory)
with open("Notices/Dependencies.txt","w") as out:
    for name, root in sorted(roots.items()):
        print("\n"+"="*72+"\n"+name+"\n",file=out)
        files=[f for f in sorted(root.iterdir()) if f.is_file() and f.name.lower().startswith(("copyright","licence","license","copying","notice")) and f.suffix not in (".go",".sh")]
        if not files: print("Upstream source  https://pkg.go.dev/"+name.replace(" ","@"),file=out)
        for f in files: print(f.name+"\n"+f.read_text(errors="replace").strip()+"\n",file=out)
