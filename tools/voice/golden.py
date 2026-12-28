"""What the original ZONOS3-Mini makes, written down for VoiceEngine's tests.

    ZONOS3=<checkout of Zyphra/zonos3-mini> python tools/voice/golden.py <model folder> <out folder>

For each case: the rows it's fed and made, the noise it drew, its scores for the first and some later steps
and its sound. The tests feed the same rows and noise and compare (`VOICE_MODEL`, `VOICE_GOLDEN`).
"""
import json, os, sys, time
root = os.environ["ZONOS3"]
sys.path[:0] = [root + "/model/src", root + "/servers/mlx/src"]
os.environ["ZONOS3_NO_WARMUP"] = "1"
import numpy as np, torch, mlx.core as mx
from zonos3_mlx import scheduler as sch
from zonos3_mlx.engine import Engine
from zonos3.tts.plan import Speaker

model, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
CASES = [
    ("plain", "Savannah_en-American_F_1", "Oh, that's a good question. Give me a second, I think I know.", None),
    ("mood", "Wyatt_en-American_M_1", "Ha, no way! Okay, tell me everything.",
     {"delivery.conversational": 2, "expressive.expressive": 4, "emotions.happy": 2, "delivery.tempo": 0.5, "pitch.pitch_range": 1}),
]
eng = Engine.load(model + "/backbone-ptq.gguf")
drawn, scores = [], []
plain_noise, plain_pick = sch.noise_for, sch.sample_row_mx
def noise_for(*a):
    n = plain_noise(*a); drawn.append(n); return n
def pick(logits, *a, **k):
    if len(scores) < 80: scores.append(np.array(logits.astype(mx.float32)))
    return plain_pick(logits, *a, **k)
sch.noise_for, sch.sample_row_mx = noise_for, pick
s = sch.Scheduler(eng, 1); s.start(warmup=False)
def put(name, x): np.ascontiguousarray(x).astype("<i4" if x.dtype.kind in "iu" else "<f4").tofile(f"{out}/{name}")
for name, voice, text, controls in CASES:
    drawn.clear(); scores.clear()
    emb = np.load(f"{model}/voices/{voice}.embedding.npy").astype(np.float32).reshape(-1)
    t = time.time()
    r = s.synthesize(dict(text=text, language="en_us", text_normalization=False, seed=7, speaker_mode="embedding", controls=controls,
                          short_text="off"), Speaker("embedding", embedding=torch.from_numpy(emb)))
    rows = np.stack([np.asarray(x) for x in r.rows])
    put(name + ".ids", r.plan.cond.input_ids.numpy()); put(name + ".rows", rows)
    put(name + ".noise", np.stack(drawn[: len(rows)])); put(name + ".scores", np.stack(scores[: len(rows)]))
    put(name + ".pcm", np.asarray(r.pcm)); put(name + ".speaker", np.asarray(r.plan.cond.speaker_embedding).reshape(-1))
    json.dump(dict(text=text, voice=voice, controls=controls or {}, eos=r.eos_frame, conditions=list(r.plan.cond.condition_values or [])),
              open(f"{out}/{name}.json", "w"))
    print(name, rows.shape, "end", r.eos_frame, round(len(r.pcm) / 44100, 2), "s of sound, took", round(time.time() - t), "s", flush=True)
s.stop()
# the words, on their own
from zonos3.tts.superbpe import payload_ids
spec = eng.config.text_tokenizer_spec
texts = ["Hello there.", "It costs $1,234.56 -- or 20% less on 24/12/2026!!  Okay?", "  two  spaces and\nlines\r\n\r\n", "Ça va? “Quotes” … naïve café, 你好，今天怎么样？", "https://example.com/a_b?c=1&d=2", "I'm in the middle of it, as you can see. Haha... wow!!!", "½ ³ ١٢٣٤ x²", "👍🏽 ok 🇨🇭", ""]
json.dump([[t, [int(i) for i in payload_ids(t, spec)]] for t in texts if t], open(f"{out}/words.json", "w"), ensure_ascii=False)
