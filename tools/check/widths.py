# a width that's measured and that what's inside is made from: `.frame(maxWidth: .infinity)` is never narrower
# than what's in it, so something a little too wide widens itself with every pass and the app stands still
# (After dark's slider, build 1080). With `minWidth: 0` in the same frame it can't.
import glob, re
for f in sorted(glob.glob('Hub/**/*.swift', recursive=True)):
    lines = open(f).read().split('\n')
    for i, l in enumerate(lines):
        if not re.search(r'onGeometryChange\(for: CG(Float|Size)\.self\) \{ \$0\.size(\.width)? \}', l): continue
        for k in range(i, max(-1, i - 5), -1):
            if '.frame(' in lines[k] and 'maxWidth: .infinity' in lines[k]:
                if 'minWidth:' not in lines[k]: print(f'{f}:{k + 1}: measured below, needs minWidth: 0')
                break
            if k < i and re.match(r'\s*\}\s*$', lines[k]): break
