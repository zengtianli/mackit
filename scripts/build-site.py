"""Build the static site, in Chinese and English, from versioned artifacts and shared measured metrics.

site/index.template.html is the only page source. site/locales/en.json translates it for /en/ through the
shared english_page module; Chinese text without a translation fails the build.
"""
from pathlib import Path
from html import escape
import hashlib
import json
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path.home() / 'Apps/apps-portal/site'))
from perf_block import standalone_section
import english_page
import product_facts

ORIGIN = 'https://mackit.tianli.cyou'

release = json.loads((ROOT / 'perf/release.json').read_text())
version = release['version']
assert (ROOT / 'VERSION').read_text().strip() == version, 'Release evidence must match VERSION'
package = next(asset for asset in release['assets']
               if asset['name'] == f'MacKit-{version}-arm64.dmg')
release_url = f'https://github.com/zengtianli/mackit/releases/tag/v{version}'
media = ROOT / 'site/media'
meta = json.loads((media / 'manifest.json').read_text())
perf = json.loads((ROOT / 'perf/lightweight.json').read_text())
measured_version = perf['version'].split(' ')[0]
measured_build = perf['version'].partition(' (')[2].removesuffix(')')
local_measurement = (measured_version == version and measured_build
                     and measured_build != str(release.get('build', '')))
historical = measured_version != version


def resource_section(lang):
    """Render the measured version faithfully, including unmeasured values/reasons."""
    block = standalone_section(ROOT / 'perf/lightweight.json', measured_version, accent='#476d59',
                               lang=lang, current_version=version)
    headline = next((row for row in perf.get('speed_gui', []) if row.get('headline')), {})
    if lang == 'en' and headline.get('key') == 'cold_launch_to_ready' and not headline.get('label_en'):
        # The record names this operation in Chinese only; the shared block would just say "Speed".
        assert block.count('<h3>Speed</h3>') == 1, 'Shared resource block changed its speed label'
        block = block.replace('<h3>Speed</h3>', '<h3>Cold launch to first screen ready</h3>', 1)
    if not (historical or local_measurement):
        return block
    public = f"v{version} ({escape(str(release.get('build', '')))})"
    if lang == 'zh':
        label = '历史实测' if historical else '本地验收构建'
        scope = (f"<p>{label} {escape(perf['version'])} 的运行实测；当前公开发行 {public}。"
                 "以下数字对应所列实测构建，不代表当前公开发行的运行表现。当前 DMG 大小见下载入口。</p>")
    else:
        label = 'Historical measurements from' if historical else 'Measured on local acceptance build'
        scope = (f"<p>{label} v{escape(perf['version'])}; not representative of the current release {public}. "
                 "The numbers describe the measured build. The current DMG size is shown next to the download button.</p>")
    # Keep the scope statement inside the one shared-rendered resource section.
    return block.replace("<div class='section-title'>", "<div class='section-title'>" + scope, 1)


out = ROOT / 'dist/site'
# Rebuild the public directory, so stale downloads/scripts cannot remain public.
if out.exists():
    shutil.rmtree(out)
out.mkdir(parents=True)
shutil.copy2(ROOT / 'site/style.css', out / 'style.css')
sys.path.insert(0, str(Path.home() / 'Dev/tools/dev/lib/tools/macapp'))
from product_icons import render_icon
render_icon(ROOT / 'icon/AppIcon.icns', out / 'icon.png')

icon_version = hashlib.sha256((out / 'icon.png').read_bytes()).hexdigest()[:10]
style_version = hashlib.sha256((ROOT / 'site/style.css').read_bytes()).hexdigest()[:10]
SHOTS = ('app.png', 'window.png', 'window-hotkeys.png')
template = (ROOT / 'site/index.template.html').read_text()
template = template.replace('icon.png"', f'icon.png?v={icon_version}"')
template = template.replace('style.css?v=__VERSION__', 'style.css?v=' + style_version)


def homepage(lang):
    """One edition of the homepage: same source, same fields, each language's own screenshots and captions."""
    page, folder, shots = template, 'media', meta['app_screenshots']
    if lang == 'en':
        folder, shots = 'media/en', meta['app_screenshots_en']
        paths = {f'media/{name}': f'{folder}/{name}' for name in SHOTS}
        page = english_page.translate(page, english_page.load_table(ROOT / 'site/locales/en.json'),
                                      {**paths, 'media/tutorial.vtt': 'media/tutorial.en.vtt'})
        # Absolute addresses (social preview, author site) are left alone by the translator.
        page = page.replace(f'{ORIGIN}/media/', f'{ORIGIN}/{folder}/')
        page = page.replace('href="https://tianli.cyou"', 'href="https://tianli.cyou/en"')
    for name in SHOTS:
        image_version = hashlib.sha256((ROOT / 'site' / folder / name).read_bytes()).hexdigest()[:10]
        page = page.replace(f'{folder}/{name}', f'{folder}/{name}?v={image_version}')
    shot_version = shots['version']
    if shots.get('build') and str(shots['build']) != str(release.get('build')):
        shot_version += f"（本机构建 {shots['build']}）" if lang == 'zh' else f" (local build {shots['build']})"
    fields = {
        '__LIGHTWEIGHT__': resource_section(lang),
        '__PKG_MB__': f"{package['bytes'] / 1_000_000:.1f}",
        '__VERSION__': version,
        '__RELEASE_URL__': release_url,
        '__CHAPTER2__': str(meta['chapters'][1]['start']),
        '__CHAPTER3__': str(meta['chapters'][2]['start']),
        '__MEDIA_VERSION__': meta['version'],
        '__SHOT_VERSION__': escape(shot_version),
    }
    for key, value in fields.items():
        page = page.replace(key, value)
    assert not re.search(r'__[A-Z0-9_]+__', page), 'Unfilled homepage placeholder'
    if lang == 'en':
        # The translator covers the template; this also covers the filled-in fields and the measured section.
        rest = page.replace(f'>{english_page.SWITCH_ZH}<', '><').replace('label="中文"', '')
        left = [line.strip()[:120] for line in re.split(r'[<>]', rest) if english_page.CJK.search(line)]
        assert not left, f'Chinese text left on the English page: {left}'
    return page


(out / 'index.html').write_text(homepage('zh'))
(out / 'en').mkdir()
(out / 'en/index.html').write_text(homepage('en'))
(out / 'sitemap.xml').write_text(english_page.sitemap(ORIGIN, ('keys.html',)))
(out / 'robots.txt').write_text(f'User-agent: *\nAllow: /\nSitemap: {ORIGIN}/sitemap.xml\n')

# Reuse the native-declaration handbook rows with the script-free site template.
handbook = (ROOT / 'site/keys.html').read_text()
rows = re.search(r'<tbody>(.*?)</tbody>', handbook, re.S).group(1)
keys = (ROOT / 'site/keys.template.html').read_text().replace('__ROWS__', rows)
keys = keys.replace('style.css?v=__VERSION__', 'style.css?v=' + style_version)
assert not re.search(r'__[A-Z0-9_]+__', keys), 'Unfilled handbook placeholder'
(out / 'keys.html').write_text(keys)
shutil.copytree(media, out / 'media')
(out / 'release.json').write_text(json.dumps(release, ensure_ascii=False, indent=2) + '\n')
# Installers and their SHA256SUMS are served by the versioned GitHub Release.
# Keep the original release evidence here; never mirror release assets into out.

# Portal-facing numbers retain the exact measurement and release scope.
facts = product_facts.from_repo(ROOT, product_id='mackit', icon='icon.png')
assert facts['version'] == version
if historical or local_measurement:
    label = '历史实测' if historical else '本地验收构建'
    facts.update(measurement_scope=label, measurement_version=perf['version'],
                 release_download_bytes=package['bytes'])
    # Keep the shared card line byte-for-byte consistent with the measurement source.
    # The resource section and structured scope fields above explain historical/local measurements.
product_facts.write(out, facts)

# A digest manifest cannot hash itself; cover every other public file.
manifest = {
    'schema_version': 1,
    'product': 'mackit',
    'version': version,
    'excludes': ['site-manifest.json'],
    'files': [{'path': str(path.relative_to(out)),
               'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
              for path in sorted(out.rglob('*')) if path.is_file()],
}
(out / 'site-manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
print(out)
