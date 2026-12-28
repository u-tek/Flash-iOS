# @Observable classes: a macro can't track two variables declared on one line
import re, sys, glob
bad = 0
for f in glob.glob('**/*.swift', recursive=True):
    if '/.build/' in f or f.startswith('build/'): continue
    L = open(f, errors='ignore').read().split('\n')
    i = 0
    while i < len(L):
        if re.search(r'@Observable\b', L[i]):
            j = i
            while j < len(L) and not re.search(r'\bclass\b', L[j]): j += 1
            depth = 0; k = j
            while k < len(L):
                line = re.sub(r'"(\\.|[^"\\])*"', '""', L[k]).split('//')[0]
                if depth == 1 and re.match(r'\s*(public |private |fileprivate |internal |private\(set\) |public private\(set\) |weak )*var ', line) and '@ObservationIgnored' not in line:
                    # a comma outside brackets that starts another name
                    d = 0; out = ''
                    for c in line:
                        if c in '([{<': d += 1
                        elif c in ')]}>': d -= 1
                        elif d <= 0: out += c
                    if re.search(r',\s*[a-z]\w*\s*(:|=|,|$)', out): print(f'{f}:{k+1}: {L[k].strip()[:140]}'); bad += 1
                depth += line.count('{') - line.count('}')
                k += 1
                if depth <= 0 and k > j + 1: break
            i = k
        else: i += 1
print('observed:', bad)
