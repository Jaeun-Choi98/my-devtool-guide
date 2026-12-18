### Maria

#### 파티션 관련 쿼리 
```sql
SELECT DISTINCT 
    TABLE_SCHEMA, 
    TABLE_NAME
FROM INFORMATION_SCHEMA.PARTITIONS
WHERE PARTITION_NAME IS NOT NULL
  AND TABLE_SCHEMA = DATABASE();
```
```sql
 SELECT 
    TABLE_SCHEMA AS 'DB명',
    TABLE_NAME AS '테이블명',
    PARTITION_NAME AS '파티션명',
    PARTITION_ORDINAL_POSITION AS '순서',
    PARTITION_METHOD AS '파티션방식',
    PARTITION_EXPRESSION AS '파티션기준컬럼',
    PARTITION_DESCRIPTION AS '파티션조건값',
    TABLE_ROWS AS '행수(추정)',
    ROUND(DATA_LENGTH / (1024 * 1024), 2) AS '데이터용량(MB)',
    ROUND(INDEX_LENGTH / (1024 * 1024), 2) AS '인덱스용량(MB)'
    FROM INFORMATION_SCHEMA.PARTITIONS
WHERE TABLE_NAME = 'toss_l_unit_event'
ORDER BY PARTITION_ORDINAL_POSITION;
```
```sql
ALTER TABLE `tcs_l_unit_event` DROP PARTITION `p202701`;

ALTER TABLE `toss_l_unit_event` 
ADD PARTITION (
    PARTITION `p20261201` VALUES LESS THAN ('2027-01-01'),
    PARTITION `p20270101` VALUES LESS THAN ('2027-02-01')
);
```

#### 스키마 데이터 용량 확인

```sql
SELECT 
    table_schema AS 'DB명',
    table_name AS '테이블명',
    table_rows AS '대략적인_행수',
    ROUND(data_length / 1024 / 1024, 2) AS '데이터_용량(MB)',
    ROUND(index_length / 1024 / 1024, 2) AS '인덱스_용량(MB)',
    ROUND((data_length + index_length) / 1024 / 1024, 2) AS '총_용량(MB)',
    ROUND((data_length + index_length) / 1024 / 1024 / 1024, 2) AS '총_용량(GB)'
FROM 
    information_schema.TABLES
WHERE 
    table_schema = 'sig_gp';
```

#### Maraidb 로그 옵션 확인

```sql
SHOW VARIABLES WHERE Variable_name IN (
    'general_log', 
    'general_log_file', 
    'slow_query_log', 
    'slow_query_log_file'
);

-- general_log_file이 /data/log/mdb.log 인 경우
SET GLOBAL general_log = 'OFF';

-- 만약 slow_query_log_file이 /data/log/mdb.log 인 경우
SET GLOBAL slow_query_log = 'OFF';

# 파일 내용만 비우기 (권장)
truncate -s 0 /data/log/mdb.log
```


### Oracle

#### 파티션 적용된 테이블 확인
``` sql
SELECT 
    SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA') AS "스키마명",
    table_name AS "테이블명"
FROM 
    user_part_tables
ORDER BY 
    table_name;

SELECT 
    SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA') AS "스키마명",
    table_name AS "테이블명"
FROM 
    DBA_PART_TABLES
ORDER BY 
    table_name;
```

####  특정 테이블의 파티션 상세 및 용량 조회
```sql
SELECT 
    SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA') AS "스키마명",
    p.table_name AS "테이블명",
    p.partition_name AS "파티션명",
    p.partition_position AS "순서",
    pt.partitioning_type AS "파티션방식",
    pk.column_name AS "파티션기준컬럼",
    p.high_value AS "파티션조건값",
    p.num_rows AS "행수(통계기준)",
    ROUND(NVL(s.bytes, 0) / (1024 * 1024), 2) AS "데이터용량(MB)"
FROM 
    user_tab_partitions p
JOIN 
    user_part_tables pt ON p.table_name = pt.table_name
LEFT JOIN 
    user_part_key_columns pk ON p.table_name = pk.name AND pk.object_type = 'TABLE'
LEFT JOIN 
    user_segments s ON p.table_name = s.segment_name AND p.partition_name = s.partition_name
WHERE 
    p.table_name = 'TOSS_L_UNIT_EVENT'
ORDER BY 
    p.partition_position;

-- 아래는 티베로용
SELECT SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA') AS "스키마명",
       p.table_name AS "테이블명",
       p.partition_name AS "파티션명",
       p.partition_no AS "순서",
       pt.partitioning_type AS "파티션방식",
       pk.column_name AS "파티션기준컬럼",
       p.bound AS "파티션조건값",
       p.num_rows AS "행수(통계기준)",
       ROUND(NVL(s.bytes, 0) / (1024 * 1024), 2) AS "데이터용량(MB)"
  FROM user_tab_partitions p
  JOIN user_part_tables pt
    ON p.table_name = pt.table_name
  LEFT JOIN user_part_key_columns pk
    ON p.table_name = pk.name
   AND pk.object_type = 'TABLE'
  LEFT JOIN user_segments s
    ON p.table_name = s.segment_name
   AND p.partition_name = s.partition_name
   AND s.segment_type = 'TABLE PARTITION'
 WHERE p.table_name = 'TCS_L_UNIT_EVENT'
 ORDER BY p.partition_no;

```

#### 파티션 생성 및 삭제 
```sql
-- 파티션 삭제
ALTER TABLE tcs_l_unit_event DROP PARTITION p202701 UPDATE GLOBAL INDEXES;

-- 파티션 추가 (날짜 타입 컬럼 기준)
ALTER TABLE toss_l_unit_event ADD PARTITION p20261201 VALUES LESS THAN (TO_DATE('2027-01-01', 'YYYY-MM-DD'));
ALTER TABLE toss_l_unit_event ADD PARTITION p20270101 VALUES LESS THAN (TO_DATE('2027-02-01', 'YYYY-MM-DD'));
```
#### 스키마 내 테이블별 데이터/인덱스 용량 확인
```sql
SELECT 
    t.owner AS "스키마명",
    t.table_name AS "테이블명",
    t.num_rows AS "대략적인_행수",
    ROUND(NVL(ts.data_bytes, 0) / 1024 / 1024, 2) AS "데이터_용량(MB)",
    ROUND(NVL(iseg.idx_bytes, 0) / 1024 / 1024, 2) AS "인덱스_용량(MB)",
    ROUND((NVL(ts.data_bytes, 0) + NVL(iseg.idx_bytes, 0)) / 1024 / 1024, 2) AS "총_용량(MB)",
    ROUND((NVL(ts.data_bytes, 0) + NVL(iseg.idx_bytes, 0)) / 1024 / 1024 / 1024, 2) AS "총_용량(GB)"
FROM 
    dba_tables t
LEFT JOIN (
    SELECT owner, segment_name, SUM(bytes) AS data_bytes
    FROM dba_segments
    WHERE segment_type LIKE 'TABLE%'
    GROUP BY owner, segment_name
) ts ON t.owner = ts.owner AND t.table_name = ts.segment_name
LEFT JOIN (
    SELECT i.table_owner, i.table_name, SUM(s.bytes) AS idx_bytes
    FROM dba_indexes i
    JOIN dba_segments s ON i.owner = s.owner AND i.index_name = s.segment_name
    WHERE s.segment_type LIKE 'INDEX%'
    GROUP BY i.table_owner, i.table_name
) iseg ON t.owner = iseg.table_owner AND t.table_name = iseg.table_name
WHERE 
    t.owner = 'SIG_GP'
ORDER BY 
    "총_용량(MB)" DESC;

```
