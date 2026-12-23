# 두리피싱 업무게시판

두리피싱 내부 업무 시스템 (ERP 1단계). 주소: https://namaxlim.github.io/duri-board/

## 기능

- **제품(SKU)**: MASTER-SLAVE 2단계. MASTER(같은 모양·모델) 아래 SLAVE(KEY SKU: 내경·색상·사이즈)를 두고 재고·주문·채널 정보는 SLAVE에 붙음
- **BOM**: 세트(판매 시 구성품 재고 자동 차감, 세트 재고는 구성품으로 자동 계산)와 제작품(조립 기록 시 부품 소모 + 제작품 재고 증가)
- 국내창고·FBA US·FBA JP 재고, CSV 내보내기/가져오기(구성품 포함), 입출고 기록 전체 보기
- **채널 재고 점검**: 판매채널에 등록된 수량이 적은 상품만 모아 보고 판단(채워야 함·품절 맞음·단종)을 표시. 쇼피파이·카페24는 Edge Function이, 스마트스토어는 사무실 NAS(`nas/smartstore_nas.py`)가 매일 아침 가져옴
- **게시판**: 게시판을 직접 만들고 삭제(휴지통 복구 가능). 게시판마다 거래처·판매채널·진행상태/기한·SKU 태그 사용 여부를 고름
- **SKU ↔ 글 연결**: 글에 SKU를 태그하면 SKU 화면의 '관련 글'에 모이고, 글의 SKU 태그를 누르면 SKU 정보·재고로 이동
- **기초정보**: 거래처, 판매채널
- **세금 대조** (`tax.html`, 관리자 전용): 홈택스 엑셀을 올려 우리 매출·매입 자료와 대조하고 부가세·종소세를 어림 계산. 금액 자료는 저장소에 두지 않고 `tax_docs` 표에만 둠
- **계정**: 가입 신청 → 관리자 승인, 비밀번호 변경·찾기. 승인된 직원만 볼 수 있음(DB 행 수준 보안 RLS)

## 보안 참고

`index.html`의 Supabase 키는 브라우저용 공개 키(anon)입니다. 데이터 보호는 DB의 RLS 규칙이 담당합니다. 서비스 키(service_role)는 절대 이 저장소에 넣지 마세요.

## DB (Supabase `DR_Intrnet`)

| 테이블 | 내용 |
|---|---|
| `members` | 직원 계정, 권한(admin/staff), 승인 여부 |
| `sku_masters` | MASTER (카테고리, 부품/세트/제작품, 브랜드·형번, 공급처, 속성) |
| `skus` | SLAVE = KEY SKU (색상, 내경, 사이즈, 가격, 안전재고) |
| `sku_components` | BOM: 세트·제작품의 구성품과 수량 |
| `sku_channels`, `stock_movements`, `sku_stock`(뷰) | 채널 정보, 입출고(세트·조립 자동 전개), 위치별 재고 |
| `color_codes` | 색상 코드표 (공통·릴시트·블랭크·카본·후지) |
| `boards`, `posts`, `post_skus`, `comments`, `attachments` | 게시판, 글, 글-SKU 태그, 댓글, 첨부 |
| `vendors`, `channels` | 거래처, 판매채널 |
| `tax_docs` | 세금 대조 자료 (관리자만 읽기·쓰기) |

`sql/` 폴더에 DB 변경 기록(마이그레이션)이 있습니다.
