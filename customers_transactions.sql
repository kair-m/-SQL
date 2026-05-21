CREATE DATABASE customers_transactions;

UPDATE customers SET Gender = NULL WHERE Gender = '';
UPDATE customers SET Age = NULL WHERE Age = '';
ALTER TABLE customers MODIFY Age INT NULL;

SELECT * FROM customers;

CREATE TABLE transactions (
date_new DATE,
id_check INT,
id_client INT,
count_products DECIMAL(10,3),
sum_payment DECIMAL(10,2)
);

LOAD DATA INFILE "C:\\ProgramData\\MySQL\\MySQL Server 8.0\\Uploads\\transactions_final.csv"
INTO TABLE transactions
FIELDS TERMINATED BY ','
LINES TERMINATED BY '\n'
IGNORE 1 ROWS;

SELECT * FROM customers;
SELECT * FROM transactions;
----------
# Список клиентов, их средний чек, средняя сумма покупок за месяц, количество транзакция за период с 01.06.2015 по 01.06.2016 (непрерывно):

WITH client_monthly_stats AS (
    -- Шаг 1: Агрегируем транзакции по клиентам и месяцам
    -- есть строки с одним id_check, но с разными суммами - эти строки по сути один чек - мы их объединям и считаем только DISCTINCT
    SELECT 
        id_client,
        DATE_FORMAT(date_new, '%Y-%m') AS month_year,
        COUNT(DISTINCT id_check) AS count_checks,
        COUNT(*) AS count_operations,
        SUM(Sum_payment) AS monthly_sum
    FROM transactions
    WHERE date_new BETWEEN '2015-06-01' AND '2016-06-01'
    GROUP BY id_client, month_year
),
continuous_clients AS (
    -- Шаг 2: Фильтруем клиентов с историей во всех 12 месяцах
    SELECT 
        id_client,
        SUM(monthly_sum) AS total_sum,
        SUM(count_checks) AS total_checks,
        SUM(count_operations) AS total_operations,
        COUNT(DISTINCT month_year) AS months_active
    FROM client_monthly_stats
    GROUP BY id_client
    HAVING months_active = 12
)
-- Шаг 3: Финальный расчет метрик
SELECT 
    c.id_client,
    ROUND(cc.total_sum / cc.total_checks, 2) AS avg_check,
    ROUND(cc.total_sum / 12, 2) AS avg_monthly_amount,
    cc.total_operations AS total_operations_count
FROM continuous_clients cc
JOIN customers c ON cc.id_client = c.id_client
ORDER BY avg_monthly_amount DESC;


# Информация в разрезе месяцев:

WITH monthly_raw AS (
    -- Шаг 1: Агрегация на уровне "Месяц - Клиент" (для корректного подсчета среднего по клиентам)
    SELECT 
        DATE_FORMAT(t.date_new, '%Y-%m-01') AS month_start,
        t.id_client,
        c.gender,
        COUNT(DISTINCT t.id_check) AS checks_in_month,
        SUM(t.sum_payment) AS revenue_in_month
    FROM transactions t
    LEFT JOIN customers c ON t.id_client = c.id_client
    WHERE t.date_new BETWEEN '2015-06-01' AND '2016-06-01'
    GROUP BY 1, 2, 3
),
monthly_metrics AS (
    -- Шаг 2: Агрегация на уровне "Месяц"
    SELECT 
        month_start,
        SUM(revenue_in_month) AS m_revenue,
        SUM(checks_in_month) AS m_checks,
        COUNT(DISTINCT id_client) AS m_unique_clients,
        -- Доли пола (операции)
        COUNT(DISTINCT CASE WHEN gender = 'M' THEN id_client END) AS count_m,
        COUNT(DISTINCT CASE WHEN gender = 'F' THEN id_client END) AS count_f,
        COUNT(DISTINCT CASE WHEN gender IS NULL THEN id_client END) AS count_na,
        -- Доли пола (затраты)
        SUM(CASE WHEN gender = 'M' THEN revenue_in_month ELSE 0 END) AS rev_m,
        SUM(CASE WHEN gender = 'F' THEN revenue_in_month ELSE 0 END) AS rev_f,
        SUM(CASE WHEN gender IS NULL THEN revenue_in_month ELSE 0 END) AS rev_na
    FROM monthly_raw
    GROUP BY 1
)
-- Шаг 3: Финальный расчет
SELECT 
    month_start,
    -- 1. Средний чек в месяц
    ROUND(m_revenue / m_checks, 2) AS avg_check,
    -- 2. Среднее кол-во операций (чеков) в месяц (просто сумма по месяцу)
    m_checks AS total_monthly_checks,
    -- 3. Кол-во клиентов
    m_unique_clients,
    -- 4. Доля операций и суммы от годовых итогов
    ROUND(m_checks / SUM(m_checks) OVER() * 100, 2) AS share_of_annual_checks_pct,
    ROUND(m_revenue / SUM(m_revenue) OVER() * 100, 2) AS share_of_annual_revenue_pct,
    -- 5. Гендерный состав (% клиентов и % затрат)
    ROUND(count_m / m_unique_clients * 100, 2) AS male_clients_pct,
    ROUND(rev_m / m_revenue * 100, 2) AS male_revenue_pct,
    ROUND(count_f / m_unique_clients * 100, 2) AS female_clients_pct,
    ROUND(rev_f / m_revenue * 100, 2) AS female_revenue_pct,
    ROUND(count_na / m_unique_clients * 100, 2) AS na_clients_pct,
    ROUND(rev_na / m_revenue * 100, 2) AS na_revenue_pct
FROM monthly_metrics
ORDER BY month_start;


# Возрастные группы, квартальные показатели:

WITH age_segmented AS (
    -- Шаг 1: Присваиваем возрастную группу каждому клиенту
    SELECT 
        t.id_check,
        t.sum_payment,
        t.date_new,
        CASE 
            WHEN c.age IS NULL THEN 'Unknown'
            ELSE CONCAT(FLOOR(c.age / 10) * 10, '-', (FLOOR(c.age / 10) * 10) + 9)
        END AS age_group,
        QUARTER(t.date_new) AS q_num,
        YEAR(t.date_new) AS q_year
    FROM transactions t
    LEFT JOIN customers c ON t.id_client = c.id_client
),
age_totals AS (
    -- Шаг 2: Считаем общие итоги по группам за весь период
    SELECT 
        age_group,
        SUM(sum_payment) AS total_revenue,
        COUNT(DISTINCT id_check) AS total_checks,
        -- Оконная функция для расчета долей от всего бизнеса
        SUM(SUM(sum_payment)) OVER() AS grand_total_revenue,
        SUM(COUNT(DISTINCT id_check)) OVER() AS grand_total_checks
    FROM age_segmented
    GROUP BY age_group
),
quarterly_stats AS (
    -- Шаг 3: Считаем показатели в разрезе кварталов
    SELECT 
        age_group,
        q_year,
        q_num,
        SUM(sum_payment) AS q_revenue,
        COUNT(DISTINCT id_check) AS q_checks
    FROM age_segmented
    GROUP BY age_group, q_year, q_num
)
-- Шаг 4: Финальный вывод (соединяем итоги и доли)
SELECT 
    t.age_group,
    t.total_revenue,
    t.total_checks,
    ROUND((t.total_revenue / t.grand_total_revenue) * 100, 2) AS revenue_share_pct,
    ROUND((t.total_checks / t.grand_total_checks) * 100, 2) AS checks_share_pct,
    -- Поквартальные средние (из агрегированных данных)
    ROUND(AVG(q.q_revenue), 2) AS avg_quarterly_revenue,
    ROUND(AVG(q.q_checks), 2) AS avg_quarterly_checks
FROM age_totals t
LEFT JOIN quarterly_stats q ON t.age_group = q.age_group
GROUP BY t.age_group, t.total_revenue, t.total_checks, t.grand_total_revenue, t.grand_total_checks
ORDER BY t.age_group;