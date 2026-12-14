-- 1.1. Какие счета чаще всего используют для снятия наличных в каждом отделении?
-- Сравниваем число снятий за всё время, поэтому валюта счёта на место не влияет.
-- В отделении 1 счета 1 и 11 делят первое место (по 2 снятия).
-- Счета 15 и 18 без операций остаются в выдаче с нулём и без места.
WITH withdrawals AS (
    SELECT a.branch_id, a.account_id, COUNT(t.transaction_id) AS withdrawal_count
    FROM accounts a
    LEFT JOIN transactions t ON t.from_account_id = a.account_id
                            AND t.transaction_type = 'withdrawal'
    GROUP BY a.branch_id, a.account_id
)
SELECT branch_id, account_id, withdrawal_count,
       CASE WHEN withdrawal_count > 0 THEN
           DENSE_RANK() OVER (PARTITION BY branch_id ORDER BY withdrawal_count DESC)
       END AS place
FROM withdrawals
ORDER BY branch_id, place NULLS LAST, account_id;

-- 1.2. Сколько времени прошло с предыдущего списания с того же счёта?
-- Учитываем снятия и исходящие переводы. При совпадении времени первым
-- идёт списание с меньшим transaction_id. У первого списания интервал NULL.
-- Счёт 1: перевод 15 января и снятие 18 января 2025 г. разделяют 2 дня 22:55.
WITH debits AS (
    SELECT from_account_id AS account_id, transaction_id, transaction_type,
           created_at, LAG(created_at) OVER (
               PARTITION BY from_account_id ORDER BY created_at, transaction_id
           ) AS previous_at
    FROM transactions
    WHERE from_account_id IS NOT NULL
)
SELECT account_id, transaction_id, transaction_type, created_at, previous_at,
       created_at - previous_at AS time_since_previous
FROM debits
ORDER BY account_id, created_at, transaction_id;

-- 1.3. Какая доля всей снятой со счёта суммы приходится на каждое снятие?
-- Счёт 11: 25 000 и 15 000 из 40 000 RUB дают 62,50% и 37,50%.
-- Счёт 14: единственное снятие 300 USD даёт 100%.
WITH withdrawals AS (
    SELECT from_account_id AS account_id, transaction_id, created_at, amount,
           SUM(amount) OVER (PARTITION BY from_account_id) AS total_amount
    FROM transactions
    WHERE transaction_type = 'withdrawal'
)
SELECT w.account_id, w.transaction_id, w.created_at, a.currency_code,
       w.amount, w.total_amount, ROUND(100 * w.amount / w.total_amount, 2) AS share_pct
FROM withdrawals w
JOIN accounts a ON a.account_id = w.account_id
ORDER BY w.account_id, w.created_at, w.transaction_id;
