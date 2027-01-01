"""Regenera el release portable de Windows sin escribir en bundle/Datos."""
import os
import json
import re
from pathlib import Path
import shutil
import subprocess as sp
import msvcrt

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
GAME = ROOT / "game"
BUILD = ROOT / "build"
WORK = BUILD / "inca"
PROJECT = WORK / "project"
OUT = WORK / "out"
BUNDLE = BUILD / "bundle"
LAUNCHER = "Rally Inca.exe"
ENGINE = "RallyIncaGame.exe"
NATIVE = "rally_native.windows.template_release.x86_64.dll"
FILES = [ENGINE, NATIVE, "libgdsqlite.windows.template_release.x86_64.dll",
         "vcruntime140.dll", "README.md", LAUNCHER]
LEGACY = ["RallyManiac.exe", "RallyManiacGame.exe"]
PROFILE = "Godot/app_userdata/Rally Maniac CDI"
EXCLUDED = re.compile(r"cortina|motor-sport-elise", re.I)


def filter_catalog(entries):
    return {key: value for key, value in entries.items() if not EXCLUDED.search(key)}


def write(path, content):
    data = content.encode("utf-8")
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)


def bundle_readme(destination):
    audit = (ROOT / "README.md").read_text(encoding="utf-8").partition("\n")[2]
    # Las rutas del repositorio no son enlaces navegables en el paquete portátil.
    audit = re.sub(r"\[([^\]]+)\]\(((?:game|tools|data|scripts)/[^)]+)\)", r"\1 (`\2`)", audit)
    audit = "\n".join(line for line in audit.splitlines()
                      if not (line.startswith("|") and EXCLUDED.search(line)))
    intro = """# Rally Inca — Créditos, procedencia y licencias

**Versión de prueba.** El inventario incluye material de desarrollo y recursos
provisionales. Hay permisos y atribuciones pendientes de confirmar antes de publicar.
Las rutas relativas corresponden al repositorio del juego.

El icono del Ford se adaptó con ayuda de IA a partir de una captura del juego.
"""
    parts = [intro, audit, "## Textos de licencia y avisos incluidos en el proyecto"]
    for path in sorted(GAME.rglob("*")):
        if EXCLUDED.search(path.relative_to(GAME).as_posix()):
            continue
        if re.fullmatch(r"(license|licence|ofl|notice|copying).*\.(txt|md)", path.name, re.I):
            notice = path.read_text(encoding="utf-8-sig")
            parts.append(f"### `{path.relative_to(ROOT).as_posix()}`\n\n~~~~text\n{notice}\n~~~~")
    write(destination / "README.md", "\n\n".join(parts) + "\n")


def prepare(template):
    # Copia incremental independiente. Solo se purgan archivos del proyecto temporal.
    keep = set()
    cache = PROJECT / ".godot/imported"
    if not cache.exists() and (GAME / ".godot/imported").exists():
        shutil.copytree(GAME / ".godot/imported", cache)

    def copy(src, rel):
        dst = PROJECT / rel
        keep.add(dst)
        if (not dst.exists() or src.stat().st_mtime_ns != dst.stat().st_mtime_ns
                or src.stat().st_size != dst.stat().st_size):
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)

    edits = {
        "project.godot": [
            ("rally_proving_ground.tscn", "rally_maniac_menu.tscn"),
            ("Godot/app_userdata/Rust Godot Vehicle Simulator", PROFILE)],
        "scripts/rally/rally_maniac_menu.gd": [
            ('"--rally-cdi" in OS.get_cmdline_user_args()', '"--classic" not in OS.get_cmdline_user_args()')],
        "scripts/rally/rally_psx_compositor_effect.gd": [
            ('psx_compositor.glsl"', 'psx_compositor.glsl.txt"')],
    }
    for folder, dirs, names in os.walk(GAME):
        if Path(folder) == GAME:
            dirs[:] = [d for d in dirs if d not in {".godot", "logs", "tmp", "tests"}]
        for name in names:
            src = Path(folder) / name
            rel = src.relative_to(GAME).as_posix()
            if EXCLUDED.search(rel):
                continue
            if name.endswith(".json"):
                text = src.read_text(encoding="utf-8-sig")
                if EXCLUDED.search(text):
                    data = json.loads(text, object_hook=filter_catalog)
                    cleaned = json.dumps(data, ensure_ascii=False, indent=2)
                    if EXCLUDED.search(cleaned):
                        raise RuntimeError(f"Referencia al Lotus Cortina en {rel}")
                    dst = PROJECT / rel
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    write(dst, cleaned + "\n")
                    keep.add(dst)
                    continue
            if rel in edits or name.lower().endswith(".tmp") or rel in {
                "export_presets.cfg", "data/weather/mapping-time-of-day.csv.import"
            }:
                continue
            copy(src, rel)
            if rel.startswith("sounds/") and rel.endswith(".wav"):
                copy(src, rel + ".pcm")
            if rel == "shaders/post/psx_compositor.glsl":
                copy(src, rel + ".txt")
    # Es una tabla de horas, no un catálogo de traducciones.
    csv_import = PROJECT / "data/weather/mapping-time-of-day.csv.import"
    if csv_import.with_suffix("") in keep:
        write(csv_import, '[remap]\n\nimporter="keep"\n')
        keep.add(csv_import)
    for rel, replacements in edits.items():
        data = (GAME / rel).read_text(encoding="utf-8")
        for old, new in replacements:
            if data.count(old) != 1:
                raise RuntimeError(f"Revisar regla de exportacion en {rel}: {old}")
            data = data.replace(old, new)
        write(PROJECT / rel, data)
        keep.add(PROJECT / rel)
    copy(ROOT / "rust/target/release/rally_native.dll", "addons/rally_native/bin/" + NATIVE)
    copy(HERE / "ford.ico", "ford.ico")
    preset = PROJECT / "export_presets.cfg"
    write(preset, f'''[preset.0]
name="Windows Desktop"
platform="Windows Desktop"
runnable=true
export_filter="all_resources"
include_filter="*.json,*.txt,*.bin,*.f16,*.pcm,*.sql,*.csv,*.ogv"
exclude_filter="*.blend,*.blend1,*.bak*,docs/history/*,*cortina*,*motor-sport-elise*"
export_path="../out/{ENGINE}"
script_export_mode=2

[preset.0.options]
custom_template/release="{template.as_posix()}"
binary_format/embed_pck=true
binary_format/architecture="x86_64"
debug/export_console_wrapper=0
application/modify_resources=true
application/icon="res://ford.ico"
application/product_name="Rally Inca"
application/file_description="Rally Inca"
application/export_angle=2
application/export_d3d12=2
''')
    keep.add(preset)
    for folder, dirs, names in os.walk(PROJECT):
        if ".godot" in dirs:
            dirs.remove(".godot")
        for name in names:
            dst = Path(folder) / name
            if dst not in keep and not (name.endswith(".import") and dst.with_suffix("") in keep):
                dst.unlink()
    # Godot conserva rutas importadas incluso tras retirar los archivos originales.
    uid_cache = PROJECT / ".godot/uid_cache.bin"
    if uid_cache.exists() and any(k in uid_cache.read_bytes().lower()
                                  for k in (b"cortina", b"motor-sport-elise")):
        uid_cache.unlink()


def build():
    godot = shutil.which(os.getenv("GODOT_BIN") or "godot")
    if not godot:
        raise RuntimeError("Configura GODOT_BIN con la ruta de Godot 4.7.1.")
    version = sp.check_output([godot, "--version"], text=True).strip()
    template = Path(os.environ["APPDATA"]) / "Godot/export_templates" / ".".join(version.split(".")[:4]) / "windows_release_x86_64.exe"
    if not template.exists() and version.startswith("4.7.1.stable"):
        template = BUILD / "templates/windows_release_x86_64.exe"
    if not template.is_file():
        raise RuntimeError(f"Instala la plantilla de exportacion de Windows para Godot {version}.")
    vswhere = Path(os.environ["ProgramFiles(x86)"]) / "Microsoft Visual Studio/Installer/vswhere.exe"
    vs = sp.check_output([vswhere, "-latest", "-products", "*", "-requires",
                          "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                          "-property", "installationPath"], text=True).strip()
    if not vs:
        raise RuntimeError("Instala Visual Studio con herramientas de C++ x64.")
    print("Compilando Rust y el lanzador...")
    temp = WORK / "temp"
    temp.mkdir(exist_ok=True)
    sp.run(["cargo", "build", "--release", "--locked"], cwd=ROOT / "rust", check=True,
           env=dict(os.environ, TEMP=str(temp), TMP=str(temp)))
    sp.run(["cmd.exe", "/d", "/c", "compile.cmd", vs, WORK], cwd=HERE, check=True)
    print("Preparando los recursos de Rally Inca...")
    prepare(template)
    log = WORK / "export.log"
    print("Exportando con Godot. Registro:", log)
    with log.open("wb") as stream:
        sp.run([godot, "--headless", "--path", PROJECT, "--export-release",
                "Windows Desktop", OUT / ENGINE], stdout=stream, stderr=sp.STDOUT, check=True)
    messages = log.read_text(encoding="utf-8", errors="replace")
    packed = [line for line in messages.splitlines() if "savepack" in line]
    if not packed or any(EXCLUDED.search(line) for line in packed):
        raise RuntimeError(f"No se pudo verificar la exclusion del Lotus Cortina. Revisa {log}")
    if "Failed loading resource:" in messages or "SCRIPT ERROR:" in messages:
        raise RuntimeError(f"Fallos de recursos o scripts al exportar. Revisa {log}")
    bundle_readme(OUT)
    for name in FILES:
        if not (OUT / name).stat().st_size:
            raise RuntimeError(f"Archivo vacio: {name}")


def verify():
    print("Probando el menu con un perfil temporal...")
    log = WORK / "menu.log"
    if (OUT / "override.cfg").exists():
        raise RuntimeError("Hay un override.cfg en la carpeta temporal.")
    if log.exists():
        log.unlink()
    result = sp.run([OUT / LAUNCHER, "--headless", "--verbose", "--log-file", log,
                     "--quit-after", "12"], cwd=OUT, timeout=120,
                    stdout=sp.DEVNULL, stderr=sp.STDOUT)
    text = log.read_text(encoding="utf-8", errors="replace") if log.exists() else ""
    if (result.returncode or "SCRIPT ERROR:" in text or "cdi_menu.ogv" not in text
            or "Failed loading resource:" in text or "Can't open dynamic library" in text):
        raise RuntimeError(f"No se pudo validar el menu. Revisa {log}")


def publish():
    # Nunca se sincroniza la carpeta completa. Datos y archivos del jugador quedan intactos.
    previous = WORK / "previous"
    previous.mkdir(exist_ok=True)
    moved, installed = [], []
    try:
        for name in [LAUNCHER, *LEGACY, *FILES[:-1]]:
            if (BUNDLE / name).exists():
                (BUNDLE / name).replace(previous / name)
                moved.append(name)
        for name in FILES:
            (OUT / name).replace(BUNDLE / name)
            installed.append(name)
    except OSError:
        for name in reversed(installed):
            (BUNDLE / name).replace(OUT / name)
        for name in reversed(moved):
            (previous / name).replace(BUNDLE / name)
        raise
    print("Actualizado:", BUNDLE / LAUNCHER)



if __name__ == "__main__":
    for directory in (PROJECT, OUT, BUNDLE):
        directory.mkdir(parents=True, exist_ok=True)
    with (WORK / "build.lock").open("wb") as lock:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        build()
        verify()
        publish()
