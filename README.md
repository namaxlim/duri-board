# 두리피싱 업무게시판

두리피싱 내부 업무 시스템 (ERP 1단계). 주소: https://namaxlim.github.io/duri-board/

## 기능

- **제품**: SKU 목록·등록·수정, 6개 채널 등록 정보, 국내창고·FBA US·FBA JP 재고(입출고 기록 합산), CSV 내보내기/가져오기, 입출고 기록 전체 보기
- **게시판**: 게시판을 직접 만들고 삭제(휴지통 복구 가능). 게시판마다 거래처·판매채널·진행상태/기한·SKU 태그 사용 여부를 고름
- **SKU ↔ 글 연결**: 글에 SKU를 태그하면 SKU 화면의 '관련 글'에 모이고, 글의 SKU 태그를 누르면 SKU 정보·재고로 이동
- **기초정보**: 거래처, 판매채널
- **계정**: 가입 신청 → 관리자 승인, 비밀번호 변경·찾기. 승인된 직원만 볼 수 있음(DB 행 수준 보안 RLS)

## 보안 참고

`index.html`의 Supabase 키는 브라우저용 공개 키(anon)입니다. 데이터 보호는 DB의 RLS 규칙이 담당합니다. 서비스 키(service_role)는 절대 이 저장소에 넣지 마세요.

## DB (Supabase `DR_Intrnet`)

| 테이블 | 내용 |
|---|---|
| `members` | 직원 계정, 권한(admin/staff), 승인 여부 |
| `skus`, `sku_channels`, `stock_movements`, `sku_stock`(뷰) | SKU 마스터, 채널 정보, 입출고, 위치별 재고 |
| `boards`, `posts`, `post_skus`, `comments`, `attachments` | 게시판, 글, 글-SKU 태그, 댓글, 첨부 |
| `vendors`, `channels` | 거래처, 판매채널 |
