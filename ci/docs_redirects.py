# Run it in the gh-pages worktree, after mike deploy (ci/docs-redirects.sh does).
#
# Before mike, the 2.x pages lived at the site root (/the-basic/routing/).
# Now each version has its own folder, so old links would break.
# This replaces every old root page with a small redirect page to the
# same page in /latest/ (or in /2.x/ when latest does not have it).
# It also writes the root index.html, 404.html, CNAME, robots.txt,
# llms.txt and llms-full.txt. ci/root_sitemap.py writes sitemap.xml.
# It runs on every deploy and always gives the same result.
import json, os, re, shutil

versions = json.load(open('versions.json'))
# blog/ is deployed by .github/workflows/blog.yaml. It is kept as it is.
names = {'.git', '.nojekyll', 'CNAME', 'versions.json', 'robots.txt', 'blog'}
for v in versions:
    names.add(v['version'])
    names.update(v['aliases'])
home = 'latest' if os.path.isdir('latest') else versions[0]['version']

# The script in <head> moves on before the page is drawn, and keeps
# the ?query and #hash. So the visitor sees no "Redirecting" page.
# The meta refresh and the <noscript> link are for no JavaScript.
def redirect(url, extra=''):
    return ('<!doctype html><html><head><meta charset="utf-8">'
            '<title>Dox</title>' + extra +
            '<link rel="canonical" href="%s">'
            '<script>location.replace("%s" + location.search + location.hash)</script>'
            '<meta http-equiv="refresh" content="0; url=%s">'
            '</head><body><noscript><a href="%s">Open the Dox docs</a></noscript></body></html>'
            % (url, url, url, url))

# collect old pages: every folder with an index.html
pages = set()
def collect(base, prefix):
    for root, _, files in os.walk(base):
        if 'index.html' in files:
            pages.add(os.path.normpath(os.path.join(prefix, os.path.relpath(root, base))))
    pages.discard('.')

for entry in os.listdir('.'):
    if entry in names:
        continue
    if os.path.isdir(entry):
        collect(entry, entry)  # old page or redirect page
        shutil.rmtree(entry)
    else:
        os.remove(entry)  # old index.html, 404.html, sitemap.xml, ...
if os.path.isdir('2.x'):
    collect('2.x', '')

for page in sorted(pages):
    target = home if os.path.isdir(os.path.join(home, page)) else '2.x'
    os.makedirs(page, exist_ok=True)
    with open(os.path.join(page, 'index.html'), 'w') as f:
        f.write(redirect('/%s/%s/' % (target, page.replace(os.sep, '/'))))

# Google found old links with the version folder inside /latest/, like
# /latest/3.x/the-basic/routing/, and reports them as 404. Each page in
# /latest/ gets a redirect page there, to the same page in /latest/.
# They go inside the latest folder, so they are written again after
# every mike deploy (mike copies the folder fresh).
def write_redirect(path, url):
    if os.path.isfile(os.path.join(path, 'index.html')):
        return  # a real page, keep it
    os.makedirs(path, exist_ok=True)
    with open(os.path.join(path, 'index.html'), 'w') as f:
        f.write(redirect(url))

if home == 'latest':
    nested = 0
    for v in versions:
        if home not in v['aliases']:
            continue  # only the version that /latest/ is a copy of
        prefix = os.path.join(home, v['version'])
        for root, dirs, files in os.walk(home):
            rel = os.path.relpath(root, home)
            if rel.split(os.sep)[0] in names:  # version folders inside latest
                dirs[:] = []
                continue
            if 'index.html' in files:
                page = '' if rel == '.' else rel.replace(os.sep, '/') + '/'
                write_redirect(os.path.normpath(os.path.join(prefix, rel)),
                               '/%s/%s' % (home, page))
                nested += 1
    # The old release notes pages are not in /latest/ any more.
    releases = {
        'core-release': '/2.x/others/releases/core-release/',
        'query-builder-release': '/2.x/others/releases/query-builder-release/',
        'v3-release': '/blog/category/releases/',
    }
    for name, url in releases.items():
        write_redirect(os.path.join(home, 'others', 'releases', name), url)
    print('redirect pages in /%s/<version>/:' % home, nested)

# X, Facebook and others do not run the script or follow the meta refresh.
# So the root page gets the link preview tags of the home page.
home_page = open(os.path.join(home, 'index.html')).read()
cards = ''.join(re.findall(r'<meta (?:property|name)="(?:og|twitter):[^>]*>', home_page))
cards = cards.replace('content="https://dartondox.dev/%s/"' % home,
                      'content="https://dartondox.dev/"')
with open('index.html', 'w') as f:
    f.write(redirect('/%s/' % home, cards))
with open('404.html', 'w') as f:
    f.write('<!doctype html><html><head><meta charset="utf-8">'
            '<title>Page not found</title></head><body>'
            '<h1>Page not found</h1><p><a href="/%s/">Go to the docs</a></p>'
            '</body></html>' % home)
with open('CNAME', 'w') as f:
    f.write('dartondox.dev\n')
# AI tools look for /llms.txt and /llms-full.txt at the site root (see
# https://llmstxt.org). They are copies of the /latest/ ones.
for name in ('llms.txt', 'llms-full.txt'):
    shutil.copy(os.path.join(home, name), name)
# robots.txt must be at the site root. Old 2.x docs stay online
# for links, but are not crawled.
with open('robots.txt', 'w') as f:
    f.write('# Algolia-Crawler-Verif: 7556FC76DBDC63BA\n'
            'User-agent: *\n'
            'Allow: /\n'
            'Disallow: /2.x/\n'
            '\n'
            '# The docs as Markdown, for AI tools:\n'
            '# https://dartondox.dev/llms.txt\n'
            '# https://dartondox.dev/llms-full.txt\n'
            '\n'
            'Sitemap: https://dartondox.dev/sitemap.xml\n'
            'Sitemap: https://dartondox.dev/blog/sitemap.xml\n')
print('redirect pages:', len(pages))
