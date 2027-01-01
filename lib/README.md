# 비슷한 상품 찾기 (카페24 신규등록 화면)

- `pic.onnx`: 사진을 숫자 64개로 바꾸는 모델. EfficientNet-Lite0(Apache License 2.0, PyPI `efficientnet_lite0_pytorch_model`)의 가중치를 ONNX로 옮기고, 우리 상품 사진 1,454장에 맞춰 1,280개를 64개로 줄임. 입력은 흰 배경 정사각형 224×224 RGB(0~1)
- `pic-index.json`: 카페24 상품번호 → [사진 파일 이름 앞 8자, 숫자 64개(int8, base64)]. 2027-01-01 기준. 그 뒤에 생긴 상품이나 사진이 바뀐 상품은 화면이 계산해 DB `cafe24_pics`에 넣음

# 게시판 본문 편집기

중국에서도 열리도록 외부 사이트에서 받지 않고 여기에 둠. 파일을 바꾸면 `index.html`의 `PTV` 숫자를 올릴 것(브라우저에 남은 옛 파일을 쓰지 않게)

- `editor.js`, `editor.css`: SunEditor 2.47.12 (MIT License, Copyright (c) 2017 JiHong Lee, https://github.com/JiHong88/SunEditor). 한국어와 쓰는 기능만 esbuild로 묶음
- `purify.js`: DOMPurify 3.5.3 (Apache License 2.0 / MPL 2.0, https://github.com/cure53/DOMPurify). 저장할 때와 볼 때 위험한 코드를 걸러 냄
