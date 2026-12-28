# requests that go out without the outbox knowing: every one has to be sent as `request.leaving(…)`
# (HubKit/Leaving.swift), be noted with SentLog.leaves, or be in the list here with the reason
import re, glob, sys
known = {   # file: how many there are, and why they aren't noted
    'Hub/Store/AppUpdater.swift': (1, 'asks for the newest version'),
    'Hub/Store/Spending.swift': (1, 'fetches prices'),
    'Hub/PC/PCProvider.swift': (2, "follows a reply on the PC, or stops it: no words"),
    'Hub/PC/PCLink.swift': (3, 'hello, what is ready, pictures it made; its post() is noted'),
    'Hub/Offline/KiwixCatalog.swift': (2, 'downloads'),
    'Hub/Offline/ZimReaderView.swift': (2, 'books on the phone'),
    'Hub/Views/SourceColumn.swift': (1, 'a page the user opened'),
    'Hub/Tools/PlacesTools.swift': (1, 'noted before the first try'),
    'Hub/Tools/ImageServers.swift': (3, 'which checkpoints there are, and the picture that was made'),
    'Hub/Accounts/SignIn.swift': (1, 'signing in: keys only'),
    'Hub/Make/SiteTester.swift': (1, 'a site on the phone'),
    'Hub/Tools/PythonShelf.swift': (1, 'the page Python runs in, on the phone'),
    'Hub/Diffusion/ComfyUIScreen.swift': (3, 'ComfyUI on the phone'),
    'Hub/Diffusion/DiffusionModels.swift': (1, 'which files a model has'),
    'Hub/Diffusion/PictureLoras.swift': (1, 'preview pictures'),
    'Hub/Add/AddSheet.swift': (1, 'looks whether a server answers'),
    'Services/DownloadManager.swift': (3, 'downloads'),
    'Services/HuggingFace.swift': (2, 'whether a model can be had'),
    'Shared/WidgetRefresh.swift': (1, 'what a widget shows, in the widget itself'),
    'HubKit/Sources/HubKit/Providers.swift': (1, 'which models an account has'),
}
call = re.compile(r'(?:session|shared|web|backgroundSession)\.(?:data|bytes|download|upload|dataTask|downloadTask|uploadTask|webSocketTask)\((?:for|from|with|withResumeData):|\bs\.downloadTask\(|\.load\(URLRequest\(|MKLocalSearch\(request|MKDirections\(request')
noted = re.compile(r'\.leaving\(|searching\(')
here = [f for d in ('Hub', 'Views', 'App', 'Services', 'Diagnostics', 'Shared', 'HubKit/Sources') for f in glob.glob(d + '/**/*.swift', recursive=True)]
for f in sorted(here):
    lines = open(f).read().split('\n')
    bare = []
    for i, l in enumerate(lines):
        code = l.split('//')[0] if 'http' not in l else l
        if not call.search(code) or noted.search(code): continue
        # noted a few lines before, in the same breath
        if any('.leaving(' in b or 'SentLog.shared.leaves(' in b or re.search(r'try (?:Self\.)?left\(', b) for b in lines[max(0, i - 8):i]): continue
        bare.append(i)
    n = known.get(f, (0, ''))[0]
    if len(bare) != n:
        for i in bare: print(f'{f}:{i + 1}: {lines[i].strip()[:120]}')
        print(f'  {f} has {len(bare)}, {n} are known')
