-- 2.1. Реестр кредитных договоров для сотрудника отделения.
-- Одна строка на договор, в том числе для счетов с несколькими владельцами.
CREATE OR REPLACE VIEW v_loan_register AS
SELECT l.contract_number, b.name AS branch_name, a.account_number,
       l.issued_at, l.principal, a.currency_code, l.term_months, l.status
FROM loans l
JOIN accounts a ON a.account_id = l.account_id
JOIN branches b ON b.branch_id = a.branch_id;

BEGIN;

SELECT * FROM v_loan_register WHERE contract_number = 'КД-2025-0001';

UPDATE loans SET status = 'overdue' WHERE contract_number = 'КД-2025-0001';

-- При повторном чтении статус уже изменился с active на overdue.
SELECT * FROM v_loan_register WHERE contract_number = 'КД-2025-0001';

ROLLBACK;

-- 2.2. Сохраняем запрос 1.3. Сортировку задаёт пользователь представления.
CREATE OR REPLACE VIEW v_withdrawal_shares AS
WITH withdrawals AS (
    SELECT from_account_id AS account_id, transaction_id, created_at, amount,
           SUM(amount) OVER (PARTITION BY from_account_id) AS total_amount
    FROM transactions
    WHERE transaction_type = 'withdrawal'
)
SELECT w.account_id, w.transaction_id, w.created_at, a.currency_code,
       w.amount, w.total_amount, ROUND(100 * w.amount / w.total_amount, 2) AS share_pct
FROM withdrawals w
JOIN accounts a ON a.account_id = w.account_id;

-- Выбрать снятия, на которые пришлось больше половины суммы, исключив
-- счета с единственным снятием. Сравниваем суммы до округления процентов.
SELECT account_id, transaction_id, currency_code, amount, total_amount,
       share_pct, total_amount - amount AS other_withdrawals
FROM v_withdrawal_shares
WHERE amount * 2 > total_amount AND amount < total_amount
ORDER BY share_pct DESC, account_id;

-- 2.3. Через это представление можно менять условия действующих кредитов.
CREATE OR REPLACE VIEW v_active_loans AS
SELECT contract_number, term_months, interest_rate, status
FROM loans
WHERE status = 'active'
WITH CHECK OPTION;

BEGIN;

-- Продлеваем срок с 36 до 37 месяцев. Договор остаётся в представлении.
UPDATE v_active_loans SET term_months = term_months + 1
WHERE contract_number = 'КД-2025-0001'
RETURNING *;

-- Статус paid допустим в loans, но нарушает условие представления.
-- Перехватываем только ожидаемую ошибку PostgreSQL, чтобы продолжить показ.
DO $$
BEGIN
    UPDATE v_active_loans SET status = 'paid'
    WHERE contract_number = 'КД-2025-0001';
    RAISE EXCEPTION 'Ожидался отказ WITH CHECK OPTION. Проверьте контрольный договор.';
EXCEPTION
    WHEN SQLSTATE '44000' THEN
        RAISE NOTICE 'WITH CHECK OPTION отклонил смену статуса (SQLSTATE %)', SQLSTATE;
END;
$$;

-- В исходной таблице срок изменён, статус по-прежнему active.
SELECT contract_number, term_months, status
FROM loans WHERE contract_number = 'КД-2025-0001';

ROLLBACK;
