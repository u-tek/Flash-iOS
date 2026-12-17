"""Extract object_info entries for chosen ComfyUI nodes from nodes.py by AST (no torch needed)."""
import ast, json, sys

COMFY = sys.argv[1]
WANT = sys.argv[2].split(",")
src = open(f"{COMFY}/nodes.py").read()
tree = ast.parse(src)

samplers_src = open(f"{COMFY}/comfy/samplers.py").read()
stree = ast.parse(samplers_src)
consts = {}
for node in stree.body:
    if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
        name = node.targets[0].id
        if name in ("KSAMPLER_NAMES", "SAMPLER_NAMES"):
            try:
                consts[name] = eval(compile(ast.Expression(node.value), "s", "eval"), dict(consts))
            except Exception as e:
                print("skip", name, e, file=sys.stderr)
# scheduler names: SCHEDULER_HANDLERS dict keys
sched = None
for node in stree.body:
    if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "SCHEDULER_HANDLERS":
        sched = [k.value for k in node.value.keys]
consts["SCHEDULER_NAMES"] = sched

class NS: pass
comfy = NS(); comfy.samplers = NS(); comfy.samplers.KSampler = NS()
comfy.samplers.KSampler.SAMPLERS = consts["SAMPLER_NAMES"]
comfy.samplers.KSampler.SCHEDULERS = consts["SCHEDULER_NAMES"]
comfy.samplers.SAMPLER_NAMES = consts["SAMPLER_NAMES"]
comfy.samplers.SCHEDULER_NAMES = consts["SCHEDULER_NAMES"]
class FP:
    @staticmethod
    def get_filename_list(kind): return [f"__LIST__{kind}"]
    @staticmethod
    def get_input_directory(): return "__INPUT__"
    @staticmethod
    def filter_files_content_types(files, kinds): return files
    @staticmethod
    def get_output_directory(): return "__OUTPUT__"
class IOs:
    def __getattr__(self, k): return k
def listdir_stub(p): return []

def const(expr):
    """A class attribute's value: literals, and IO.X names (RETURN_TYPES = (IO.CONDITIONING,))."""
    try: return ast.literal_eval(expr)
    except Exception: pass
    try: return eval(compile(ast.Expression(expr), "attr", "eval"), {"IO": IOs(), "MAX_RESOLUTION": 16384, "__builtins__": {}})
    except Exception: return None

display = {}
for node in tree.body:
    if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "NODE_DISPLAY_NAME_MAPPINGS":
        display = ast.literal_eval(node.value)

out = {}
classes = {n.name: n for n in tree.body if isinstance(n, ast.ClassDef)}
mapping = {}
for node in tree.body:
    if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "NODE_CLASS_MAPPINGS":
        for k, v in zip(node.value.keys, node.value.values):
            mapping[k.value] = v.id

for name in WANT:
    cls = classes[mapping.get(name, name)]
    attrs = {}
    for b in cls.body:
        if isinstance(b, ast.Assign) and isinstance(b.targets[0], ast.Name):
            v = const(b.value)
            if v is not None: attrs[b.targets[0].id] = v
    # inherit simple attrs from base classes in nodes.py
    for base in cls.bases:
        if isinstance(base, ast.Name) and base.id in classes:
            for b in classes[base.id].body:
                if isinstance(b, ast.Assign) and isinstance(b.targets[0], ast.Name) and b.targets[0].id not in attrs:
                    v = const(b.value)
                    if v is not None: attrs[b.targets[0].id] = v
    fn = None
    c = cls
    while fn is None:
        fn = next((b for b in c.body if isinstance(b, ast.FunctionDef) and b.name == "INPUT_TYPES"), None)
        if fn is None:
            c = classes[c.bases[0].id]
    class Meta(type):
        def __getattr__(cls, k):
            # helper class methods we don't evaluate (e.g. VAELoader.vae_list): a file-list placeholder
            kind = {"vae_list": "vae"}.get(k, k)
            return lambda *a, **kw: [f"__LIST__{kind}"]
    S = Meta("S", (), attrs)
    env = {"comfy": comfy, "folder_paths": FP, "MAX_RESOLUTION": 16384, "s": S, "cls": S, "IO": IOs(),
           "os": type("os", (), {"listdir": staticmethod(listdir_stub), "path": type("p", (), {"isfile": staticmethod(lambda p: True), "join": staticmethod(lambda *a: "/".join(a))})}),
           "sorted": sorted, "list": list, "dict": dict}
    body = fn.body
    # run the function body: replace 'return X' by assignment
    code = ast.Module(body=[*body[:-1], ast.Assign(targets=[ast.Name("__r", ast.Store())], value=body[-1].value)], type_ignores=[])
    ast.fix_missing_locations(code)
    loc = dict(env)
    exec(compile(code, name, "exec"), loc)
    inputs = loc["__r"]
    # files list placeholder for LoadImage
    if name in ("LoadImage", "LoadImageMask"):
        for k, v in inputs["required"].items():
            if k == "image": inputs["required"][k] = ["__LIST__input", v[1] if len(v) > 1 else {"image_upload": True}]
    rt = attrs.get("RETURN_TYPES", ())
    info = {
        "input": inputs,
        "input_order": {k: list(v.keys()) for k, v in inputs.items()},
        "is_input_list": attrs.get("INPUT_IS_LIST", False),
        "output": list(rt),
        "output_is_list": list(attrs.get("OUTPUT_IS_LIST", [False] * len(rt))),
        "output_name": list(attrs.get("RETURN_NAMES", rt)),
        "name": name,
        "display_name": display.get(name, name),
        "description": attrs.get("DESCRIPTION", ""),
        "python_module": "nodes",
        "category": attrs.get("CATEGORY", "sd"),
        "output_node": bool(attrs.get("OUTPUT_NODE", False)),
        "has_intermediate_output": False,
        "search_aliases": attrs.get("SEARCH_ALIASES", []),
    }
    if "OUTPUT_TOOLTIPS" in attrs: info["output_tooltips"] = list(attrs["OUTPUT_TOOLTIPS"])
    if attrs.get("DEPRECATED"): info["deprecated"] = True
    if "ESSENTIALS_CATEGORY" in attrs: info["essentials_category"] = attrs["ESSENTIALS_CATEGORY"]
    out[name] = info

def fix(o):
    # tuples -> lists, huge ints stay ints
    if isinstance(o, tuple): return [fix(x) for x in o]
    if isinstance(o, list): return [fix(x) for x in o]
    if isinstance(o, dict): return {k: fix(v) for k, v in o.items()}
    return o
print(json.dumps(fix(out), indent=1))
