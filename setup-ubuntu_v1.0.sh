#!/usr/bin/env bash
#==============================================================================
# Ubuntu 24.04 Server 초기 설정 자동화 스크립트 (설치 / 설정 / 검증)
#
# 사용법:
#   sudo ./setup-ubuntu.sh                      # 기본값 + 비밀번호는 프롬프트로 입력
#   sudo USERNAME=dev PASSWORD='pw' ./setup-ubuntu.sh
#   sudo NTP_MODE=chrony CHRONY_SERVER=10.0.0.10 ./setup-ubuntu.sh
#   sudo ./setup-ubuntu.sh --verify-only        # 검증만 수행
#
# 환경변수:
#   USERNAME       생성할 계정명                (기본: theroad)
#   PASSWORD       계정/Samba 비밀번호          (미지정 시 입력 프롬프트)
#   NTP_MODE       timesyncd | chrony | ntp     (기본: timesyncd)
#   NTP_SERVERS    timesyncd/ntp용 서버 목록    (기본: time.bora.net time.nuri.net time2.kriss.re.kr)
#   CHRONY_SERVER  chrony용 내부 NTP 서버       (비우면 기본 pool 유지)
#   TIMEZONE       타임존                       (기본: Asia/Seoul)
#   NOFILE_LIMIT   사용자 nofile 제한           (기본: 2048)
#
#   [dnsmasq]
#   SKIP_DNSMASQ   1 이면 dnsmasq 단계 전체 생략 (systemd-resolved 도 건드리지 않음)
#   DNS_UPSTREAM   /etc/resolv.conf 에 넣을 외부 DNS, 공백 구분 (기본: 8.8.8.8)
#   DNS_DOMAIN     로컬 도메인(domain=)          (기본: theroad.web.com)
#   DNSMASQ_LISTEN listen-address 값             (기본: 127.0.0.1,<자동감지한 서버 IP>)
#   DNS_HOSTS      /etc/hosts 에 등록할 레코드, ';' 구분 (기본: 없음)
#                  예) DNS_HOSTS="192.168.1.10 server1.theroad.web.com;192.168.1.20 server2.theroad.web.com"
#
# 여러 번 실행해도 안전하도록(idempotent) 작성되었습니다.
#==============================================================================
set -euo pipefail

USERNAME="${USERNAME:-theroad}"
PASSWORD="${PASSWORD:-9203}"
NTP_MODE="${NTP_MODE:-timesyncd}"
NTP_SERVERS="${NTP_SERVERS:-time.bora.net time.nuri.net time2.kriss.re.kr}"
CHRONY_SERVER="${CHRONY_SERVER:-}"
TIMEZONE="${TIMEZONE:-Asia/Seoul}"
NOFILE_LIMIT="${NOFILE_LIMIT:-2048}"
SKIP_DNSMASQ="${SKIP_DNSMASQ:-0}"
DNS_UPSTREAM="${DNS_UPSTREAM:-8.8.8.8}"
DNS_DOMAIN="${DNS_DOMAIN:-theroad.web.com}"
DNSMASQ_LISTEN="${DNSMASQ_LISTEN:-}"
DNS_HOSTS="${DNS_HOSTS:-}"
VERIFY_ONLY=0
[[ "${1:-}" == "--verify-only" ]] && VERIFY_ONLY=1

LOG_FILE="/var/log/setup-ubuntu.log"
export DEBIAN_FRONTEND=noninteractive

# ---------- 출력 유틸 ----------
C_G=$'\e[32m'; C_R=$'\e[31m'; C_Y=$'\e[33m'; C_B=$'\e[34m'; C_0=$'\e[0m'
info()  { echo "${C_B}[INFO]${C_0} $*"; }
warn()  { echo "${C_Y}[WARN]${C_0} $*"; }
step()  { echo; echo "${C_B}==== $* ====${C_0}"; }

PASS=0; FAIL=0
check() {  # check "설명" 명령...
    local desc="$1"; shift
    if "$@" >/dev/null 2>&1; then
        echo "  ${C_G}[PASS]${C_0} $desc"; PASS=$((PASS+1))
    else
        echo "  ${C_R}[FAIL]${C_0} $desc"; FAIL=$((FAIL+1))
    fi
}

# ---------- 설정 파일 유틸 ----------
backup_once() { [[ -f "$1" && ! -f "$1.orig" ]] && cp -a "$1" "$1.orig" || true; }

# key=value 형태 설정 (활성 라인 교체 → 주석 라인 교체 → 없으면 추가)
set_conf() {
    local file="$1" key="$2" value="$3"
    if grep -qE "^[[:space:]]*${key}=" "$file"; then
        sed -i -E "s|^[[:space:]]*${key}=.*|${key}=${value}|" "$file"
    elif grep -qE "^[[:space:]]*#[[:space:]]*${key}=" "$file"; then
        sed -i -E "0,/^[[:space:]]*#[[:space:]]*${key}=.*/s||${key}=${value}|" "$file"
    else
        echo "${key}=${value}" >> "$file"
    fi
}

# 파일 끝에 라인이 없을 때만 추가
append_once() { grep -qxF "$2" "$1" 2>/dev/null || echo "$2" >> "$1"; }

#==============================================================================
# 사전 점검
#==============================================================================
preflight() {
    step "사전 점검"
    if [[ $EUID -ne 0 ]]; then
        echo "root 권한이 필요합니다: sudo $0" >&2; exit 1
    fi
    . /etc/os-release
    if [[ "${VERSION_ID:-}" != "24.04" ]]; then
        warn "Ubuntu 24.04가 아닙니다 (현재: ${PRETTY_NAME}). 계속 진행합니다."
    else
        info "OS: ${PRETTY_NAME}"
    fi
    case "$NTP_MODE" in timesyncd|chrony|ntp) ;; *)
        echo "NTP_MODE는 timesyncd | chrony | ntp 중 하나여야 합니다." >&2; exit 1;;
    esac
    if [[ $VERIFY_ONLY -eq 0 && -z "$PASSWORD" ]]; then
        read -r -s -p "계정 '$USERNAME' 의 비밀번호(Samba 공용): " PASSWORD; echo
        read -r -s -p "비밀번호 확인: " PW2; echo
        [[ "$PASSWORD" == "$PW2" && -n "$PASSWORD" ]] || { echo "비밀번호가 비었거나 일치하지 않습니다." >&2; exit 1; }
    fi
}

#==============================================================================
# 1. 계정 생성
#==============================================================================
setup_user() {
    step "1. 계정 생성"
    if id "$USERNAME" &>/dev/null; then
        info "계정 '$USERNAME' 이미 존재 - 생성 생략"
    else
        adduser --disabled-password --gecos "" "$USERNAME"
        info "계정 '$USERNAME' 생성"
    fi
    echo "${USERNAME}:${PASSWORD}" | chpasswd
    adduser "$USERNAME" sudo >/dev/null
}

#==============================================================================
# 2. Vim
#==============================================================================
setup_vim() {
    step "2. Vim 설치 및 설정"
    apt-get update -qq
    apt-get install -y -qq vim
    local home; home=$(getent passwd "$USERNAME" | cut -d: -f6)
    cat > "$home/.vimrc" <<'EOF'
set number
set ai
set si
set cindent
set shiftwidth=4
set tabstop=4
set ignorecase
set hlsearch
set expandtab
set background=dark
set nocompatible
set fileencodings=utf-8,euc-kr
set bs=indent,eol,start
set history=1000
set ruler
set nobackup
set title
set showmatch
set nowrap
set wmnu
EOF
    chown "$USERNAME:$USERNAME" "$home/.vimrc"
}

#==============================================================================
# 3. Samba
#==============================================================================
setup_samba() {
    step "3. Samba 설치 및 설정"
    apt-get install -y -qq samba
    local home; home=$(getent passwd "$USERNAME" | cut -d: -f6)
    backup_once /etc/samba/smb.conf

    if ! grep -qE "^\[${USERNAME}\]" /etc/samba/smb.conf; then
        cat >> /etc/samba/smb.conf <<EOF

[${USERNAME}]
    comment = user account
    path = ${home}
    valid users = ${USERNAME}
    writable = yes
    create mask = 0644
    directory mask = 0755
EOF
    fi
    # 비대화형 Samba 비밀번호 등록 (이미 있으면 갱신)
    printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | smbpasswd -a -s "$USERNAME" >/dev/null
    testparm -s >/dev/null 2>&1 || { echo "smb.conf 문법 오류" >&2; exit 1; }
    systemctl enable smbd >/dev/null 2>&1
    systemctl restart smbd
}

#==============================================================================
# 4. net-tools
#==============================================================================
setup_nettools() {
    step "4. net-tools 설치"
    apt-get install -y -qq net-tools
}

#==============================================================================
# 5. vsftpd
#==============================================================================
setup_vsftpd() {
    step "5. FTP (vsftpd) 설치 및 설정"
    apt-get install -y -qq vsftpd
    local f=/etc/vsftpd.conf
    backup_once "$f"

    set_conf $f listen YES
    set_conf $f listen_ipv6 NO
    set_conf $f anonymous_enable NO
    set_conf $f local_enable YES
    set_conf $f write_enable YES
    set_conf $f local_umask 022
    set_conf $f secure_chroot_dir /var/run/vsftpd/empty
    set_conf $f pam_service_name vsftpd
    set_conf $f chroot_local_user YES
    set_conf $f allow_writeable_chroot YES
    set_conf $f use_localtime YES
    set_conf $f xferlog_enable YES
    set_conf $f dirmessage_enable YES
    set_conf $f ftpd_banner "Welcome to My FTP Server!"

    mkdir -p /var/run/vsftpd/empty
    systemctl enable vsftpd >/dev/null 2>&1
    systemctl restart vsftpd
}

#==============================================================================
# 6. 메시지 큐 파라미터
#==============================================================================
setup_msgqueue() {
    step "6. 메시지 큐 파라미터 설정"
    local f=/etc/sysctl.d/90-msgqueue.conf
    cat > "$f" <<'EOF'
kernel.msgmax=65536
kernel.msgmnb=1048576
kernel.msgmni=16384
EOF
    sysctl -q -p "$f"
}

#==============================================================================
# 7. 파일 핸들 수
#==============================================================================
setup_filehandles() {
    step "7. 파일 핸들 수 설정"
    echo "fs.file-max=9223372036854775807" > /etc/sysctl.d/91-filemax.conf
    sysctl -q -p /etc/sysctl.d/91-filemax.conf

    local lim=/etc/security/limits.conf
    backup_once "$lim"
    # 기존 동일 사용자 nofile 설정 제거 후 재작성
    sed -i -E "/^${USERNAME}[[:space:]]+(soft|hard)[[:space:]]+nofile/d" "$lim"
    {
        echo "${USERNAME}    soft    nofile    ${NOFILE_LIMIT}"
        echo "${USERNAME}    hard    nofile    ${NOFILE_LIMIT}"
    } >> "$lim"
    warn "nofile 제한은 사용자가 다시 로그인/재부팅해야 적용됩니다."
}

#==============================================================================
# 8. 네트워크 유틸리티 / 시간 동기화
#==============================================================================
setup_time() {
    step "8. 시간 동기화 (${NTP_MODE})"
    timedatectl set-timezone "$TIMEZONE"

    case "$NTP_MODE" in
    timesyncd)
        backup_once /etc/systemd/timesyncd.conf
        cat > /etc/systemd/timesyncd.conf <<EOF
[Time]
NTP=${NTP_SERVERS}
FallbackNTP=ntp.ubuntu.com
RootDistanceMaxSec=5
PollIntervalMinSec=32
PollIntervalMaxSec=2048
EOF
        systemctl enable systemd-timesyncd >/dev/null 2>&1 || true
        timedatectl set-ntp true
        systemctl restart systemd-timesyncd
        ;;
    chrony)
        systemctl disable --now systemd-timesyncd >/dev/null 2>&1 || true   # 충돌 방지
        apt-get install -y -qq chrony
        local c=/etc/chrony/chrony.conf
        backup_once "$c"
        if [[ -n "$CHRONY_SERVER" ]]; then
            sed -i -E 's/^(pool[[:space:]].*)$/# \1/' "$c"
            sed -i -E '/^server .* iburst prefer$/d' "$c"
            append_once "$c" "server ${CHRONY_SERVER} iburst prefer"
        fi
        grep -qE '^makestep' "$c" && sed -i -E 's/^makestep.*/makestep 1.0 3/' "$c" \
            || echo "makestep 1.0 3" >> "$c"
        systemctl enable chrony >/dev/null 2>&1
        systemctl restart chrony
        ;;
    ntp)
        systemctl disable --now systemd-timesyncd >/dev/null 2>&1 || true
        apt-get install -y -qq ntp
        local n=/etc/ntp.conf
        backup_once "$n"
        for s in $NTP_SERVERS; do append_once "$n" "server $s iburst"; done
        systemctl enable ntp >/dev/null 2>&1
        systemctl restart ntp
        ;;
    esac
}

setup_netutils() {
    step "8.2~8.3 traceroute / tcpdump 설치"
    apt-get install -y -qq traceroute tcpdump
}

#==============================================================================
# 9. dnsmasq
#==============================================================================
detect_ip() {
    ip -4 route get 1.1.1.1 2>/dev/null \
        | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}'
}

setup_dnsmasq() {
    step "9. dnsmasq 설치 및 설정"

    # 9.1 systemd-resolved 비활성화 + resolv.conf 교체 (설치 전에 외부 DNS 확보)
    info "systemd-resolved 비활성화, resolv.conf 재작성 (upstream: ${DNS_UPSTREAM})"
    systemctl disable --now systemd-resolved >/dev/null 2>&1 || true
    ls -lh /etc/resolv.conf 2>/dev/null || true
    rm -f /etc/resolv.conf                      # 심볼릭 링크여도 링크만 삭제됨
    : > /etc/resolv.conf
    for ns in $DNS_UPSTREAM; do echo "nameserver $ns" >> /etc/resolv.conf; done

    # 9.2 재부팅 시 resolv.conf 초기화 방지 (NetworkManager 사용 시에만)
    local nm=/etc/NetworkManager/NetworkManager.conf
    if [[ -f "$nm" ]]; then
        backup_once "$nm"
        if grep -qE '^[[:space:]]*dns=' "$nm"; then
            sed -i -E 's/^[[:space:]]*dns=.*/dns=none/' "$nm"
        elif grep -q '^\[main\]' "$nm"; then
            sed -i '/^\[main\]/a dns=none' "$nm"
        else
            printf '\n[main]\ndns=none\n' >> "$nm"
        fi
        systemctl is-active --quiet NetworkManager && systemctl reload NetworkManager || true
        info "NetworkManager: dns=none 설정"
    else
        info "NetworkManager 미사용 - dns=none 설정 생략"
    fi

    # 9.3 설치 (dig 검증용 dnsutils 포함)
    apt-get update -qq
    apt-get install -y -qq dnsmasq dnsutils

    # 9.4 설정 (관리 블록 방식: 재실행 시 블록만 교체)
    local conf=/etc/dnsmasq.conf
    [[ -f "${conf}.bak" ]] || cp -a "$conf" "${conf}.bak"
    sed -i '/^# BEGIN setup-ubuntu dnsmasq$/,/^# END setup-ubuntu dnsmasq$/d' "$conf"

    local listen="$DNSMASQ_LISTEN"
    if [[ -z "$listen" ]]; then
        local ip; ip=$(detect_ip || true)
        listen="127.0.0.1${ip:+,$ip}"
    fi

    {
        echo "# BEGIN setup-ubuntu dnsmasq"
        echo "port=53"
        echo "domain-needed"
        echo "bogus-priv"
        if [[ -f /usr/share/dnsmasq/trust-anchors.conf ]]; then
            echo "conf-file=/usr/share/dnsmasq/trust-anchors.conf"
            echo "dnssec"
        else
            echo "# trust-anchors.conf 없음 -> DNSSEC 생략"
        fi
        echo "strict-order"
        echo "expand-hosts"
        echo "domain=${DNS_DOMAIN}"
        echo "listen-address=${listen}"
        echo "log-queries"
        echo "log-facility=/var/log/dnsmasq.log"
        echo "# END setup-ubuntu dnsmasq"
    } >> "$conf"
    [[ -f /usr/share/dnsmasq/trust-anchors.conf ]] || warn "trust-anchors.conf 가 없어 DNSSEC 을 설정하지 않았습니다."
    info "listen-address=${listen}  (IP가 바뀌는 환경이면 DNSMASQ_LISTEN 으로 고정 주소 지정)"

    # 9.5 호스트 등록 (/etc/hosts 관리 블록)
    backup_once /etc/hosts
    sed -i '/^# BEGIN setup-ubuntu dnsmasq hosts$/,/^# END setup-ubuntu dnsmasq hosts$/d' /etc/hosts
    if [[ -n "$DNS_HOSTS" ]]; then
        local entries e
        IFS=';' read -ra entries <<< "$DNS_HOSTS"
        {
            echo "# BEGIN setup-ubuntu dnsmasq hosts"
            for e in "${entries[@]}"; do
                e=$(echo "$e" | xargs)
                [[ -n "$e" ]] && echo "$e"
            done
            echo "# END setup-ubuntu dnsmasq hosts"
        } >> /etc/hosts
    else
        info "DNS_HOSTS 미지정 - /etc/hosts 레코드 추가 없음"
    fi

    # 9.6 문법 검사 후 (재)시작
    dnsmasq --test || { echo "dnsmasq 설정 문법 오류 (/etc/dnsmasq.conf 확인)" >&2; exit 1; }
    systemctl enable dnsmasq >/dev/null 2>&1
    systemctl restart dnsmasq
    sleep 1
}

#==============================================================================
# 검증
#==============================================================================
pkg_ok()      { dpkg -s "$1" 2>/dev/null | grep -q '^Status: install ok installed'; }
svc_active()  { systemctl is-active --quiet "$1"; }
sysctl_eq()   { [[ "$(sysctl -n "$1")" == "$2" ]]; }
port_listen() { ss -ltn | awk '{print $4}' | grep -qE "[:.]$1\$"; }
port_listen_udp() { ss -lun | awk '{print $5}' | grep -qE "[:.]$1\$"; }
conf_has()    { grep -qE "$2" "$1"; }

verify() {
    step "검증"
    PASS=0; FAIL=0
    local home; home=$(getent passwd "$USERNAME" | cut -d: -f6 || true)

    echo "[계정]"
    check "계정 '$USERNAME' 존재"            id "$USERNAME"
    check "sudo 그룹 소속"                    bash -c "id -nG '$USERNAME' | tr ' ' '\n' | grep -qx sudo"

    echo "[패키지]"
    for p in vim samba net-tools vsftpd traceroute tcpdump; do
        check "패키지 $p 설치됨" pkg_ok "$p"
    done
    [[ "$NTP_MODE" == chrony ]] && check "패키지 chrony 설치됨" pkg_ok chrony
    [[ "$NTP_MODE" == ntp    ]] && check "패키지 ntp 설치됨"    pkg_ok ntp

    echo "[Vim]"
    check "~/.vimrc 존재"                     test -s "$home/.vimrc"
    check "~/.vimrc 에 set number 포함"       conf_has "$home/.vimrc" '^set number$'

    echo "[Samba]"
    check "smb.conf 문법 (testparm)"          testparm -s
    check "[$USERNAME] 공유 정의됨"           conf_has /etc/samba/smb.conf "^\[${USERNAME}\]"
    check "Samba 사용자 등록됨"               bash -c "pdbedit -L | grep -q '^${USERNAME}:'"
    check "smbd 서비스 active"                svc_active smbd
    check "TCP 445 listen"                    port_listen 445

    echo "[vsftpd]"
    check "vsftpd 서비스 active"              svc_active vsftpd
    check "TCP 21 listen"                     port_listen 21
    check "anonymous_enable=NO"               conf_has /etc/vsftpd.conf '^anonymous_enable=NO'
    check "local_enable=YES"                  conf_has /etc/vsftpd.conf '^local_enable=YES'
    check "write_enable=YES"                  conf_has /etc/vsftpd.conf '^write_enable=YES'
    check "chroot_local_user=YES"             conf_has /etc/vsftpd.conf '^chroot_local_user=YES'
    check "allow_writeable_chroot=YES"        conf_has /etc/vsftpd.conf '^allow_writeable_chroot=YES'
    check "FTP 배너 응답 (220)"               bash -c 'exec 3<>/dev/tcp/127.0.0.1/21 && timeout 3 head -n1 <&3 | grep -q "^220"'

    echo "[메시지 큐]"
    check "kernel.msgmax=65536"               sysctl_eq kernel.msgmax 65536
    check "kernel.msgmnb=1048576"             sysctl_eq kernel.msgmnb 1048576
    check "kernel.msgmni=16384"               sysctl_eq kernel.msgmni 16384
    check "재부팅 후에도 유지 (sysctl.d)"     test -s /etc/sysctl.d/90-msgqueue.conf

    echo "[파일 핸들]"
    check "fs.file-max=9223372036854775807"   sysctl_eq fs.file-max 9223372036854775807
    check "limits.conf soft nofile"           conf_has /etc/security/limits.conf "^${USERNAME}[[:space:]]+soft[[:space:]]+nofile[[:space:]]+${NOFILE_LIMIT}"
    check "limits.conf hard nofile"           conf_has /etc/security/limits.conf "^${USERNAME}[[:space:]]+hard[[:space:]]+nofile[[:space:]]+${NOFILE_LIMIT}"

    echo "[시간 동기화: $NTP_MODE]"
    check "타임존 = $TIMEZONE"                bash -c "timedatectl show -p Timezone --value | grep -qx '$TIMEZONE'"
    case "$NTP_MODE" in
    timesyncd)
        check "systemd-timesyncd active"      svc_active systemd-timesyncd
        check "timesyncd.conf NTP 서버 설정"  conf_has /etc/systemd/timesyncd.conf '^NTP='
        ;;
    chrony)
        check "chrony active"                 svc_active chrony
        check "systemd-timesyncd 비활성"      bash -c '! systemctl is-active --quiet systemd-timesyncd'
        check "chronyc tracking 응답"         chronyc tracking
        [[ -n "$CHRONY_SERVER" ]] && check "chrony 서버 $CHRONY_SERVER 설정" conf_has /etc/chrony/chrony.conf "^server ${CHRONY_SERVER} "
        ;;
    ntp)
        check "ntp active"                    svc_active ntp
        ;;
    esac
    # 동기화는 네트워크/서버 상태에 따라 시간이 걸릴 수 있어 경고로만 처리
    if [[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" == "yes" ]]; then
        echo "  ${C_G}[PASS]${C_0} 시간 동기화 완료 (NTPSynchronized=yes)"; PASS=$((PASS+1))
    else
        warn "아직 시간 동기화 전입니다(NTPSynchronized=no). 잠시 후 'timedatectl' 로 재확인하세요."
    fi

    echo "[네트워크 유틸]"
    for c in netstat traceroute tcpdump; do check "명령어 $c 사용 가능" command -v "$c"; done

    if [[ "$SKIP_DNSMASQ" != "1" ]]; then
        echo "[dnsmasq]"
        check "패키지 dnsmasq 설치됨"             pkg_ok dnsmasq
        check "패키지 dnsutils(dig) 설치됨"       pkg_ok dnsutils
        check "systemd-resolved 중지됨"           bash -c '! systemctl is-active --quiet systemd-resolved'
        check "systemd-resolved 부팅 시 비활성"   bash -c '! systemctl is-enabled --quiet systemd-resolved'
        check "resolv.conf 가 일반 파일(링크 아님)" test ! -L /etc/resolv.conf
        check "resolv.conf 에 nameserver 존재"    conf_has /etc/resolv.conf '^nameserver[[:space:]]+[0-9.]+'
        check "resolv.conf 가 127.0.0.1 을 가리키지 않음(루프 방지)" bash -c "! grep -qE '^nameserver[[:space:]]+127\.' /etc/resolv.conf"
        check "dnsmasq 설정 문법 (--test)"        dnsmasq --test
        check "dnsmasq 서비스 active"             svc_active dnsmasq
        check "dnsmasq 부팅 시 자동 시작"         systemctl is-enabled --quiet dnsmasq
        check "UDP 53 listen"                     port_listen_udp 53
        check "TCP 53 listen"                     port_listen 53
        check "설정 블록 존재 (domain-needed 등)" conf_has /etc/dnsmasq.conf '^domain-needed$'
        check "domain=${DNS_DOMAIN}"              conf_has /etc/dnsmasq.conf "^domain=${DNS_DOMAIN}\$"
        check "listen-address 설정됨"             conf_has /etc/dnsmasq.conf '^listen-address=127\.0\.0\.1'

        # 등록한 호스트가 실제로 응답하는지
        local entries e ip name
        IFS=';' read -ra entries <<< "$DNS_HOSTS"
        for e in "${entries[@]}"; do
            e=$(echo "$e" | xargs); [[ -z "$e" ]] && continue
            ip=${e%% *}; name=${e#* }; name=${name%% *}
            check "dig A ${name} -> ${ip}"        bash -c "dig +time=3 +tries=1 +short @127.0.0.1 '${name}' A | grep -qx '${ip}'"
        done
        check "dig 외부 도메인 질의 (google.com)" bash -c "dig +time=3 +tries=1 +short @127.0.0.1 google.com A | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\$'"
        check "질의 로그 기록됨 (/var/log/dnsmasq.log)" bash -c "sleep 1; grep -q 'query\[A\]' /var/log/dnsmasq.log"

        # DNSSEC 검증은 시간 동기화/업스트림 상태에 좌우되므로 경고로만 처리
        if grep -q '^dnssec$' /etc/dnsmasq.conf; then
            if dig +dnssec +time=3 +tries=1 @127.0.0.1 ietf.org A 2>/dev/null | grep '^;; flags:' | grep -qw ad; then
                echo "  ${C_G}[PASS]${C_0} DNSSEC 검증 응답 (ad 플래그)"; PASS=$((PASS+1))
            else
                warn "DNSSEC ad 플래그 미확인. 시간 동기화·업스트림(DNSSEC 지원 여부)을 확인하세요."
            fi
        fi
    fi

    echo
    echo "=================================================="
    echo " 검증 결과:  ${C_G}PASS ${PASS}${C_0}  /  ${C_R}FAIL ${FAIL}${C_0}"
    echo "=================================================="
    [[ $FAIL -eq 0 ]]
}

#==============================================================================
# main
#==============================================================================
main() {
    preflight
    if [[ $VERIFY_ONLY -eq 0 ]]; then
        setup_user
        setup_vim
        setup_samba
        setup_nettools
        setup_vsftpd
        setup_msgqueue
        setup_filehandles
        setup_time
        setup_netutils
        # DNS 변경은 다른 단계(apt, NTP 도메인 조회)에 영향을 주므로 마지막에 수행
        [[ "$SKIP_DNSMASQ" == "1" ]] || setup_dnsmasq
    fi
    local rc=0
    verify || rc=$?
    if [[ $VERIFY_ONLY -eq 0 ]]; then
        echo
        info "완료. 로그: $LOG_FILE"
        warn "nofile 제한 적용을 위해 재부팅(또는 재로그인)을 권장합니다."
        info "FTP 에러 로그: sudo tail -f /var/log/vsftpd.log"
    fi
    return $rc
}

mkdir -p "$(dirname "$LOG_FILE")"
main "$@" 2>&1 | tee -a "$LOG_FILE"
exit "${PIPESTATUS[0]}"
