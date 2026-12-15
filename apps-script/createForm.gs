/**
 * 제주 여행자 불편 사항 설문 - 구글 폼 자동 생성 스크립트
 * (docs/설문지.md 와 같은 10문항)
 *
 * 사용법: script.google.com 에서 새 프로젝트를 만들고 이 코드를 붙여 넣은 뒤
 *         createJejuSurveyForm 함수를 선택해 [실행]을 누르세요.
 *         처음 한 번은 권한 승인이 필요합니다.
 */

var FORM_TITLE = '제주 여행자 불편 사항 설문';
var FORM_DESC = '제주 여행 중 겪는 불편을 알아보기 위한 설문입니다. 응답은 앱 기획에만 사용하며, 약 3분이 걸립니다.';

// type: 'single' 하나만 선택 / 'multi' 모두 선택 / 'text' 자유 서술
var QUESTIONS = [
  { type: 'single', required: true, title: '연령대를 선택해 주세요.',
    options: ['10대~20대', '30대', '40대', '50대', '60대 이상'] },
  { type: 'single', required: true, title: '제주에는 어떻게 오셨나요?',
    options: ['혼자', '연인·부부', '친구', '가족(아이 동반)', '가족(성인만)', '단체·직장 모임'] },
  { type: 'single', required: true, title: '제주에서 주로 어떻게 이동하셨나요?',
    options: ['렌터카', '택시', '버스 등 대중교통', '자전거·전동 킥보드', '도보', '투어·셔틀 이용'] },
  { type: 'single', required: true, title: '이동할 때 가장 불편했던 점은 무엇인가요?', help: '하나만 선택해 주세요.',
    options: ['대중교통 배차 간격이 길다', '버스 노선·시간표 정보를 찾기 어렵다', '택시가 잘 잡히지 않는다',
              '주차할 곳이 부족하다', '운전·길 찾기가 어렵다(내비게이션 오류, 좁은 길 등)', '불편한 점이 없었다'] },
  { type: 'single', required: true, title: '여행 일정을 짤 때 가장 불편했던 점은 무엇인가요?', help: '하나만 선택해 주세요.',
    options: ['정보가 너무 많아 믿을 만한 곳을 고르기 어렵다', '지역별 거리·이동 시간을 가늠하기 어렵다',
              '날씨 변화에 맞춰 일정을 바꾸기 어렵다', '예약이 필요한 곳을 놓치거나 마감되어 있다',
              '여러 앱을 오가야 해서 번거롭다', '불편한 점이 없었다'] },
  { type: 'single', required: true, title: '식당·카페를 찾을 때 가장 불편했던 점은 무엇인가요?', help: '하나만 선택해 주세요.',
    options: ['광고성 후기가 많아 믿기 어렵다', '대기 시간이 길고 미리 알기 어렵다', '영업시간·휴무일 정보가 정확하지 않다',
              '현지인이 가는 숨은 맛집을 찾기 어렵다', '가격이 예상보다 높다', '불편한 점이 없었다'] },
  { type: 'single', required: true, title: '관광지·오름 등을 방문할 때 가장 불편했던 점은 무엇인가요?', help: '하나만 선택해 주세요.',
    options: ['탐방로 통제·휴장 정보를 미리 알기 어렵다', '혼잡도(사람이 얼마나 많은지)를 알 수 없다',
              '주차장·화장실 등 편의시설 정보가 부족하다', '난이도·소요 시간 정보가 부정확하다',
              '안내 표지판·설명이 부족하다', '불편한 점이 없었다'] },
  { type: 'single', required: true, title: '제주에서 갑자기 생기는 변수 중 가장 곤란했던 것은 무엇인가요?', help: '하나만 선택해 주세요.',
    options: ['갑작스러운 비·바람·안개', '항공편·배편 결항이나 지연', '렌터카·숙소 관련 문제',
              '가려던 곳의 임시 휴업·통제', '응급 상황(병원·약국을 찾기 어려움)', '겪은 적 없다'] },
  { type: 'multi', required: true, title: '여행 중 사용하는 정보 수단은 무엇인가요?', help: '해당하는 것을 모두 선택해 주세요.',
    options: ['지도 앱(네이버·카카오·구글 등)', '포털 검색·블로그', 'SNS(인스타그램·유튜브 등)',
              '여행 전문 앱', '관광 안내소·지인 추천', '기타'] },
  { type: 'text', required: false, title: '제주 여행 중 "이런 앱이 있었다면 좋겠다"고 느낀 점을 자유롭게 적어 주세요.',
    help: '비워 두고 제출하셔도 괜찮아요.' }
];

function createJejuSurveyForm() {
  var form = FormApp.create(FORM_TITLE);
  form.setDescription(FORM_DESC);
  form.setCollectEmail(false);
  form.setProgressBar(true);          // 진행 표시줄
  form.setConfirmationMessage('고맙수다! 소중한 의견을 잘 받았습니다.');

  QUESTIONS.forEach(function (q) {
    var item;
    if (q.type === 'single') {
      item = form.addMultipleChoiceItem();
      item.setChoiceValues(q.options);
    } else if (q.type === 'multi') {
      item = form.addCheckboxItem();
      item.setChoiceValues(q.options);
    } else {
      item = form.addParagraphTextItem();
    }
    item.setTitle(q.title).setRequired(q.required);
    if (q.help) item.setHelpText(q.help);
  });

  Logger.log('편집 주소: ' + form.getEditUrl());
  Logger.log('응답 주소: ' + form.getPublishedUrl());
  return form.getPublishedUrl();
}
