<p align="center"><img src="mmix-logo.svg" alt="MMIX" width="500"></p><!-- markdownlint-disable-line MD033 MD041 -->

한국어 | [English](README.en.md)

도널드 커누스의 **MMIXware**를 한글 문학적 프로그램(GWEB)과 Go로 옮겼다.
MMIX는 커누스가 『The Art of Computer Programming』을 위해 설계한 64비트 RISC 컴퓨터이고,
MMIXware는 그 명세와 어셈블러, 시뮬레이터를 CWEB으로 쓴 패키지다.

원본의 모든 절을 옮겼고, 옮긴이가 덧붙인 설명에는 "보충:"이라고 적었다.
Go 프로그램의 출력은 C 원본의 출력과 바이트 단위로 대조했다.
옮기면서 찾은 원본의 버그는 [BUGS.md](BUGS.md)에 있다.

## 구성

| 디렉터리 | 원본 | 내용 |
| --- | --- | --- |
| `mmixal/` | `mmixal.w` | 어셈블러 |
| `mmixsim/` | `mmix-sim.w` | 단순 시뮬레이터(원본의 `mmix`) |
| `mmmix/` | `mmmix.w`, `mmix-pipe.w`, `mmix-config.w`, `mmix-mem.w` | 파이프라인 메타 시뮬레이터 |
| `mmotype/` | `mmotype.w` | 목적 파일 보기 |
| `mmixarith/` | `mmix-arith.w` | 정수와 부동소수점 산술 라이브러리 |
| `mmixio/` | `mmix-io.w` | 입출력 라이브러리 |
| `abstime/` | `abstime.w` | 시뮬레이터의 고유 번호(`rN`)를 만드는 도구 |
| `nnix/`, `nnixfs/` | 없음 | 새로 만든 [NNIX 커널](#nnix-커널)과 디스크 도구 |
| `examples/` | | 커누스의 예제와 시험 프로그램 |

MMIX 아키텍처의 명세(`mmix-doc.w`)는 루트의 `mmixdoc.gw`에 있다.

## 설치

Go만 있으면 된다.

```sh
go install ./mmixal ./mmixsim ./mmotype ./mmmix ./nnixfs
```

소스는 `.gw`이고 `.go`는 거기서 뽑아낸 것이다. 소스를 고치려면 GWEB이,
문서를 조판하려면 `luatex`, `kotexgweb`, `luamplib`도 있어야 한다.

```sh
make        # .gw에서 .go를 뽑고 시험한다
make doc    # .pdf를 만든다
make twill  # 쪽마다 미니 색인을 단 .pdf를 만든다(gtwill, python3 필요)
```

## 사용법

```sh
cd examples
mmixal hello.mms                     # 어셈블: hello.mmo
mmixsim hello                        # 실행
mmixsim -t2 -l -s hello              # 추적과 통계
mmotype hello.mmo                    # 목적 파일 보기

mmixsim -Dhello.mmb hello            # 메타 시뮬레이터용 덤프
mmmix -s plain.mmconfig hello.mmb    # 파이프라인에서 실행
```

메타 시뮬레이터 `mmmix`는 `-s`를 빼면 대화형으로 돈다. 프롬프트에 사이클 수를 넣으면 그만큼 실행하고,
`h`는 도움말, `q`는 끝내기다. 파이프라인과 캐시의 구성은 `.mmconfig` 파일로 정한다.
다른 옵션은 각 프로그램을 인자 없이 실행하면 나온다.

## NNIX 커널

커누스는 MMIX의 운영체제에 NNIX라는 이름만 붙이고 만들지는 않았다.
이 저장소의 `nnix/nnix.mms`는 `mmmix`에서 도는 작은 NNIX로, 요구 페이징, 선점형 프로세스,
`Fork`·`Exec`·`Wait`, 파일 시스템, 인터럽트 입출력을 갖추었다.
다음은 디스크에 프로그램을 넣고 셸을 띄우는 예다.

```sh
cd examples
make -C .. nnix
mmixal hello.mms
mmixsim -Dsh.mmb ../nnix/sh
nnixfs mkfs disk.img
nnixfs put disk.img hello.mmo
mmmix -s -k../nnix/nnix.mmo -ddisk.img plain.mmconfig sh.mmb
```

셸에서 `hello`를 입력하면 실행되고, `exit`으로 끝낸다.
옵션 `-k`(커널)와 `-d`(디스크)는 원본에 없는 것이며, 쓰지 않으면 `mmmix`는 원본과 똑같이 동작한다.
자세한 설계는 `nnix/nnix.mms`의 주석에 적었다.

## 읽는 순서

문서는 `make doc`으로 만든다.

1. **MMIX 배우기**: `mmixdoc`, `mmixal`의 앞 두 장, `mmixsim`의 앞 두 장
2. **단순 시뮬레이터**: `mmixarith`, `mmixio`, `mmixsim`의 나머지, `mmotype`
3. **파이프라인**: `mmixpipe`, `mmixconfig`, `mmixmem`, `mmmix`

## 저작권

원본 MMIXware © 1999 Donald E. Knuth. 이 저장소는 원본을 고쳐 새 이름을 붙인 것이며
**MMIXware의 일부가 아니다.** 원본은
[커누스의 누리집](https://www-cs-faculty.stanford.edu/~knuth/mmix.html)에서 받을 수 있다.
