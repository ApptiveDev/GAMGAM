import '../../data/api/api_client.dart';

/// 약속 참여하기가 서버에서 거절됐을 때 보여줄 문구.
String joinErrorMessage(Object error) {
  if (error is! ApiException) return '서버에 연결하지 못했어요. 잠시 후 다시 시도해 주세요';
  return switch (error.code) {
    // 끝난 약속은 400으로 거절한다.
    'BAD_REQUEST' => '이미 끝난 약속이에요',
    'APPOINTMENT_NOT_FOUND' => '약속을 찾을 수 없어요',
    _ => '참여하지 못했어요. 잠시 후 다시 시도해 주세요',
  };
}

/// 투표하기·후보 추가·투표 시작이 서버에서 거절됐을 때 보여줄 문구.
String voteErrorMessage(Object error) {
  if (error is! ApiException) return '서버에 연결하지 못했어요. 잠시 후 다시 시도해 주세요';
  return switch (error.code) {
    'POLL_CLOSED' => '투표가 이미 끝났어요',
    'APPOINTMENT_HOST_ONLY' => '이 투표는 약속장만 후보를 추가할 수 있어요',
    'DUPLICATE_CANDIDATE' => '이미 후보에 있어요',
    'VOTE_NOT_ALLOWED' => '이미 정해진 항목이에요',
    // 지난 시간을 후보로 올리면 400으로 거절한다.
    'BAD_REQUEST' || 'VALIDATION_ERROR' => '지난 시간이나 잘못된 값은 올릴 수 없어요',
    _ => '잠시 문제가 생겼어요. 조금 뒤에 다시 시도해 주세요',
  };
}
