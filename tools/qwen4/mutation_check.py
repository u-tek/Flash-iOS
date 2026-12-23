#!/usr/bin/env python3
"""Sanity check that the tiny-model test detects plausible porting mistakes.

Usage: python mutation_check.py WORKDIR   (WORKDIR holds tiny_q4/ and tiny_q4_fm/)
"""
import sys, json, numpy as np
sys.path.insert(0, '.')
import qwen4_ref as R
S = sys.argv[1]
toks = json.load(open(S + '/tiny_q4/ref_tokens.json'))['tokens']; ref = np.load(S + '/tiny_q4/ref_logits.npy')
def run(name, patch):
    m = R.Qwen4Ref(S + '/tiny_q4_fm'); undo = patch(m)
    out = np.stack([m.step(t)[0] for t in toks]); d = np.abs(out - ref).max()
    if undo: undo()
    print(f"{name:40s} max|diff| {d:.3e} {'(caught)' if d > 1e-3 else '(NOT CAUGHT)'}")
orig_rows = R.Qwen4Ref.ngram_rows
def p_hash(m):
    def bad(self, tok):
        rows = orig_rows(self, tok); return [(h, (r + 1) % self.ng['head_vocab_sizes'][h]) for h, r in rows]
    R.Qwen4Ref.ngram_rows = bad
    return lambda: setattr(R.Qwen4Ref, 'ngram_rows', orig_rows)
def p_eos(m):
    def bad(self, tok):
        save = self.ng['eos_token_id']; self.ng['eos_token_id'] = -1
        try: return orig_rows(self, tok)
        finally: self.ng['eos_token_id'] = save
    R.Qwen4Ref.ngram_rows = bad
    return lambda: setattr(R.Qwen4Ref, 'ngram_rows', orig_rows)
def p_conv(m):
    w = m.mat('model.layers.1.ple.conv1d'); m.cache['model.layers.1.ple.conv1d'] = w[:, ::-1].copy()
def p_gate(m):
    m.tc['output_gate_type'] = 'silu'
orig_mix = R.Qwen4Ref.hc_mix
def p_inj(m):
    def bad(self, prefix, Hs, inject=True):
        x, inj = orig_mix(self, prefix, Hs, inject); return x, (inj / 2 if inj is not None else None)
    R.Qwen4Ref.hc_mix = bad
    return lambda: setattr(R.Qwen4Ref, 'hc_mix', orig_mix)
orig_rope = R.Qwen4Ref.rope
def p_rope(m):
    def bad(self, x, pos): return orig_rope(self, x, pos + 1)
    R.Qwen4Ref.rope = bad
    return lambda: setattr(R.Qwen4Ref, 'rope', orig_rope)
orig_ple = R.Qwen4Ref.ple
def p_noconvhist(m):
    def bad(self, layer, Hs, tok):
        self.ple_hist[:] = 0; return orig_ple(self, layer, Hs, tok)
    R.Qwen4Ref.ple = bad
    return lambda: setattr(R.Qwen4Ref, 'ple', orig_ple)
for n, p in [('ngram row +1', p_hash), ('ignore EOS reset in n-gram', p_eos), ('PLE conv taps reversed', p_conv),
             ('DeltaNet gate silu instead of sigmoid', p_gate), ('hc inject without x2', p_inj), ('RoPE position +1', p_rope),
             ('PLE conv history dropped', p_noconvhist)]:
    run(n, p)
def p_rope_inter(m):
    def bad(self, x, pos):
        rd = self.rd; inv = 1.0 / (self.theta ** (np.arange(0, rd, 2) / rd)); a = pos * inv
        c, s = np.cos(a), np.sin(a); x = x.copy(); e, o = x[..., 0:rd:2].copy(), x[..., 1:rd:2].copy()
        x[..., 0:rd:2] = e * c - o * s; x[..., 1:rd:2] = o * c + e * s; return x
    R.Qwen4Ref.rope = bad
    return lambda: setattr(R.Qwen4Ref, 'rope', orig_rope)
def p_rope_off(m):
    R.Qwen4Ref.rope = lambda self, x, pos: x
    return lambda: setattr(R.Qwen4Ref, 'rope', orig_rope)
run('RoPE interleaved pairs (GPT-J style)', p_rope_inter)
run('RoPE disabled', p_rope_off)
def p_qsa(old, new):
    """The sparse-attention step with one piece of its source changed."""
    import inspect, textwrap
    orig = R.Qwen4Ref.qsa_select; src = textwrap.dedent(inspect.getsource(orig)); assert src.count(old) == 1, old
    def patch(m):
        ns = dict(vars(R)); exec(src.replace(old, new), ns); R.Qwen4Ref.qsa_select = ns['qsa_select']
        return lambda: setattr(R.Qwen4Ref, 'qsa_select', orig)
    return patch
for n, old, new in [('sparse: scores not cut off at 0', ', 0).sum(axis=1)', ', -1e9).sum(axis=1)'),
                    ('sparse: group rotated at its last token', 'pos - g + 1)', 'pos)'),
                    ('sparse: unfinished group left out', 'np.arange(groups * g, n)', 'np.arange(0)'),
                    ('sparse: one group too few', 'score, budget // g)', 'score, budget // g - 1)'),
                    ('sparse: starts a group late', 'if groups <= budget // g:', 'if groups <= budget // g + 1:'),
                    ('sparse: norm before the mean', 'st[1] = qk[nh * dim:]', 'st[1] = group_rms(qk[nh * dim:], dim, self.eps)')]:
    run(n, p_qsa(old, new))
