### Maria

#### 파티션 관련 쿼리 
```
SELECT DISTINCT 
    TABLE_SCHEMA, 
    TABLE_NAME
FROM INFORMATION_SCHEMA.PARTITIONS
WHERE PARTITION_NAME IS NOT NULL
  AND TABLE_SCHEMA = DATABASE();
```
```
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
```
ALTER TABLE `tcs_l_unit_event` DROP PARTITION `p202701`;

ALTER TABLE `toss_l_unit_event` 
ADD PARTITION (
    PARTITION `p20261201` VALUES LESS THAN ('2027-01-01'),
    PARTITION `p20270101` VALUES LESS THAN ('2027-02-01')
);
```

#### 스키마 데이터 용량 확인

```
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

```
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
