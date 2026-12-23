"""LibriSpeech clips for DictationTests: N.flac and N.txt in the folder given (needs pyarrow).

The 73 clips of hf-internal-testing/librispeech_asr_dummy (CC BY 4.0), every other one.
"""
import pathlib, sys, urllib.request
import pyarrow.parquet as pq

URL = "https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy/resolve/main/clean/validation-00000-of-00001.parquet"
out = pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
urllib.request.urlretrieve(URL, out / "clips.parquet")
rows = pq.read_table(out / "clips.parquet", columns=["audio", "text"]).to_pylist()[::2]
for i, r in enumerate(rows):
    sound = r["audio"]["bytes"]
    assert sound[:4] == b"fLaC", sound[:4]
    (out / f"{i}.flac").write_bytes(sound)
    (out / f"{i}.txt").write_text(r["text"])
print(len(rows), "clips")
