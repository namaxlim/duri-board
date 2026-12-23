# -*- coding: utf-8 -*-
"""두리피싱 스마트스토어 등록 수량 가져오기 (시놀로지 NAS용)

NAS의 작업 스케줄러가 10분마다 실행한다. 하루에 한 번, 아침 7시 4분이 지나면 가져온다.
네이버 상품을 읽기만 하고, 고치지 않는다. 네이버 시크릿은 이 파일에도 NAS에도 없다.
바로 가져와 보려면 끝에 --now 를 붙인다.
"""
import json, os, socket, sys, time, urllib.error, urllib.request

RELAY = os.environ.get("RELAY_URL", "https://pfefraablqlbwrolifta.supabase.co/functions/v1/smartstore-relay")
NAVER = os.environ.get("NAVER_URL", "https://api.commerce.naver.com/external")
KEY = os.environ.get("NAS_KEY", "").strip()
GAP = float(os.environ.get("GAP", "0.6"))

# 네이버에는 IPv4 주소만 등록할 수 있으므로 IPv4로만 접속한다
_gai = socket.getaddrinfo
socket.getaddrinfo = lambda h, p, family=0, *a, **k: _gai(h, p, socket.AF_INET, *a, **k)


def say(*a):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), *a, flush=True)


def call(url, data=None, headers=None, tries=6):
    """실패하면 쉬었다가 다시 시도한다. 4xx는 429만 다시 시도한다."""
    last = ""
    for i in range(tries):
        try:
            req = urllib.request.Request(url, data=data, headers=headers or {})
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read().decode("utf-8") or "{}")
        except urllib.error.HTTPError as e:
            last = "%s %s" % (e.code, e.read().decode("utf-8", "replace")[:300])
            if e.code != 429 and e.code < 500:
                break
        except Exception as e:
            last = "%s: %s" % (type(e).__name__, e)
        if i + 1 < tries:
            time.sleep(min(2 * (i + 1), 10) if GAP else 0)
    raise RuntimeError(last)


def relay(body, tries=4):
    return call(RELAY, json.dumps(body, ensure_ascii=False).encode("utf-8"),
                {"x-nas-key": KEY, "Content-Type": "application/json"}, tries)


def products(auth):
    """전체 상품 목록: 원상품번호 -> 목록 정보"""
    found, page, seen = {}, 1, 0
    while True:
        b = call(NAVER + "/v1/products/search", json.dumps({"page": page, "size": 100, "orderType": "NO"}).encode(),
                 dict(auth, **{"Content-Type": "application/json"}))
        seen += len(b.get("contents") or [])
        for c in b.get("contents") or []:
            chans = c.get("channelProducts") or [{}]
            chans.sort(key=lambda x: x.get("channelServiceType") != "STOREFARM")
            found[c["originProductNo"]] = chans[0]
        if page >= int(b.get("totalPages") or 0) or not b.get("contents"):
            total = int(b.get("totalElements") or 0)
            return found, seen, total
        page += 1
        time.sleep(GAP)


KEEP = ("statusType", "name", "stockQuantity")


def slim(d):
    """상세설명처럼 큰 내용은 빼고 필요한 것만 보낸다"""
    o = d.get("originProduct") or {}
    a = o.get("detailAttribute") or {}
    out = {k: o.get(k) for k in KEEP}
    out["images"] = {"representativeImage": (o.get("images") or {}).get("representativeImage")}
    out["detailAttribute"] = {"sellerCodeInfo": a.get("sellerCodeInfo"), "optionInfo": a.get("optionInfo")}
    return {"originProduct": out, "smartstoreChannelProduct": {
        "channelProductDisplayStatusType": (d.get("smartstoreChannelProduct") or {}).get("channelProductDisplayStatusType")}}


def main():
    if not KEY:
        sys.exit("NAS_KEY가 비어 있습니다. 작업 스케줄러의 명령을 확인해 주세요.")
    s = relay({"action": "start", "force": "--now" in sys.argv})
    if not s.get("run"):
        say(s.get("why"), "| NAS IP:", s.get("ip"))
        return
    rid = s["run_id"]
    try:
        say("시작 | NAS IP:", s.get("ip"))
        t = call(NAVER + "/v1/oauth2/token", s["token_body"].encode(), {"Content-Type": "application/x-www-form-urlencoded"}, 3)
        auth = {"Authorization": "Bearer " + t["access_token"]}
        found, seen, total = products(auth)
        say("상품 %d개" % len(found))
        if not found or seen < total:
            raise RuntimeError("상품 목록을 끝까지 읽지 못함 (%d / %d)" % (seen, total))
        buf, n = [], 0
        for no, l in found.items():
            time.sleep(GAP)
            try:
                d = slim(call("%s/v2/products/origin-products/%s" % (NAVER, no), None, auth))
            except RuntimeError as e:
                if str(e).startswith("404"):  # 읽는 사이에 삭제된 상품
                    continue
                raise
            buf.append({"no": no, "l": l, "d": d})
            n += 1
            if len(buf) >= 50:
                relay({"action": "rows", "run_id": rid, "items": buf})
                buf = []
                say("%d / %d" % (n, len(found)))
        if buf:
            relay({"action": "rows", "run_id": rid, "items": buf})
        r = relay({"action": "finish", "run_id": rid, "ok": True})
        if not r.get("ok"):
            raise SystemExit("저장 마무리 실패: %s" % r.get("error"))
        say("완료: 상품 %d개, 옵션 %s개" % (n, r.get("count")))
    except (Exception, KeyboardInterrupt) as e:
        r = relay({"action": "finish", "run_id": rid, "ok": False, "error": str(e) or type(e).__name__})
        say("실패:", r.get("error") or e)
        sys.exit(1)


if __name__ == "__main__":
    main()
