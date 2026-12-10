#!/bin/bash

# 인자값(사용자명, 비밀번호) 확인
if [ $# -ne 2 ]; then
    echo "사용법: sudo $0 <사용자이름> <비밀번호>"
    exit 1
fi

USERNAME=$1
PASSWORD=$2

if id "$USERNAME" &>/dev/null; then
    echo "⚠️ 오류: '$USERNAME' 계정은 이미 존재합니다."
    exit 1
fi

# 홈 디렉토리(-m)와 bash 셸(-s)을 지정하여 계정 생성
useradd -m -s /bin/bash "$USERNAME"

# 비밀번호 설정
echo "$USERNAME:$PASSWORD" | chpasswd

# sudo 그룹 추가
usermod -aG sudo "$USERNAME"

echo "✅ '$USERNAME' 계정이 자동으로 생성되었습니다."
