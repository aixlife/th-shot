"""글자 단위 OCR 정확도 (표준 라이브러리만).

사용: python -I qa/ocr-accuracy.py <정답.txt> <인식.txt> [--json]
      python -I qa/ocr-accuracy.py --self-test
정확도 = 1 - Levenshtein(정답, 인식) / len(정답)
  nospace : 공백·줄바꿈을 모두 지운 뒤 비교 (주 지표)
  spaced  : 줄바꿈은 공백 하나로, 연속 공백은 하나로 정리한 뒤 비교
"""
import difflib
import json
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")


def levenshtein(a: str, b: str) -> int:
    if len(a) < len(b):
        a, b = b, a
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def no_space(s: str) -> str:
    return re.sub(r"\s+", "", s)


def spaced(s: str) -> str:
    return re.sub(r"\s+", " ", s).strip()


def accuracy(gt: str, hyp: str) -> float:
    if not gt:
        return 1.0 if not hyp else 0.0
    return max(0.0, 1.0 - levenshtein(gt, hyp) / len(gt))


def errors(gt: str, hyp: str, limit: int = 20) -> list:
    out = []
    sm = difflib.SequenceMatcher(None, gt, hyp, autojunk=False)
    for op, i1, i2, j1, j2 in sm.get_opcodes():
        if op == "equal":
            continue
        out.append(f"{gt[i1:i2] or '∅'}→{hyp[j1:j2] or '∅'}")
        if len(out) >= limit:
            break
    return out


def evaluate(gt_raw: str, hyp_raw: str) -> dict:
    g0, h0 = no_space(gt_raw), no_space(hyp_raw)
    g1, h1 = spaced(gt_raw), spaced(hyp_raw)
    d0 = levenshtein(g0, h0)
    return {
        "acc_nospace": round(accuracy(g0, h0) * 100, 2),
        "acc_spaced": round(accuracy(g1, h1) * 100, 2),
        "gt_chars": len(g0),
        "distance": d0,
        "gt_chars_spaced": len(g1),
        "distance_spaced": levenshtein(g1, h1),
        "errors": errors(g0, h0),
    }


def read(path: str) -> str:
    with open(path, encoding="utf-8-sig") as f:
        return f.read()


def self_test() -> int:
    cases = [
        ("스크린샤트", "스크린사트", 80.0),
        ("스크린샤트", "스크린샤트", 100.0),
        ("가 나\r\n다", "가나다", 100.0),
        ("abcd", "", 0.0),
    ]
    ok = True
    for gt, hyp, want in cases:
        got = evaluate(gt, hyp)["acc_nospace"]
        mark = "PASS" if abs(got - want) < 1e-9 else "FAIL"
        ok &= mark == "PASS"
        print(f"{mark} {gt!r} vs {hyp!r}: {got}% (기대 {want}%) {evaluate(gt, hyp)['errors']}")
    return 0 if ok else 1


def main(argv: list) -> int:
    if "--self-test" in argv:
        return self_test()
    args = [a for a in argv if not a.startswith("--")]
    if len(args) != 2:
        print(__doc__)
        return 2
    r = evaluate(read(args[0]), read(args[1]))
    if "--json" in argv:
        print(json.dumps(r, ensure_ascii=False))
    else:
        print(f"정확도(공백 제외) {r['acc_nospace']}%  ({r['gt_chars']}자 중 거리 {r['distance']})")
        print(f"정확도(공백 포함) {r['acc_spaced']}%  ({r['gt_chars_spaced']}자 중 거리 {r['distance_spaced']})")
        print("틀린 부분: " + (", ".join(r["errors"]) if r["errors"] else "없음"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
