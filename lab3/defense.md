# Лабораторная работа № 3. Разбор для защиты

**Тема работы** — аналитические запросы и представления в PostgreSQL. База данных банка построена в ЛР № 1 и дополнена в ЛР № 2. В работе используются счета, операции, отделения и кредитные договоры.

Примеры приведены для данных из [инструкции по запуску](README.md). Время операций указано по Москве. В каждой части есть полный SQL и краткий ответ для защиты. Демонстрации с изменениями данных нужно выполнять целиком, включая `ROLLBACK`.

## Часть 1. Аналитические запросы

[Исходный файл](part1_queries.sql) содержит три запроса. В каждом используется оконная функция. Окно определяет, какие строки участвуют в вычислении для текущей строки. Например, для каждого снятия можно вычислить общую сумму всех снятий с того же счёта и сохранить детализацию по операциям.

### 1.1. Сравнение объектов

**Задача.** Определить, с каких счетов чаще всего снимают наличные в каждом отделении. Сравнивается число снятий за всё время, поэтому валюта счёта на место не влияет.

~~~sql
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
~~~

Выражение `WITH withdrawals AS (...)` задаёт промежуточный результат с одной строкой на счёт. Условие отбора снятий стоит в `ON` у `LEFT JOIN`. Если у счёта нет снятий, он остаётся в выдаче, а поля операции равны `NULL`. Поэтому `COUNT(t.transaction_id)` возвращает ноль. При использовании `COUNT(*)` для такого счёта получилась бы единица.

Затем `PARTITION BY branch_id` начинает рейтинг заново для каждого отделения. Сортировка по убыванию ставит счета с наибольшим числом снятий первыми. Выражение `CASE` оставляет место пустым, если снятий нет. Внешний `ORDER BY` упорядочивает счета с одинаковыми местами по идентификатору.

**Результат для отделения № 1**

| Отделение | Счёт | Число снятий | Место |
|---|---:|---:|---:|
| 1 | 1 | 2 | 1 |
| 1 | 11 | 2 | 1 |
| 1 | 2 | 1 | 2 |
| 1 | 10 | 1 | 2 |
| 1 | 14 | 1 | 2 |
| 1 | 3 | 0 | NULL |
| 1 | 17 | 0 | NULL |

Во всех отделениях запрос возвращает 18 счетов, включая счета 15 и 18 без операций.

**Почему выбрана функция DENSE_RANK?**

| Значение | ROW_NUMBER() | RANK() | DENSE_RANK() |
|---:|---:|---:|---:|
| 100 | 1 | 1 | 1 |
| 100 | 2 | 1 | 1 |
| 80 | 3 | 3 | 2 |
| 60 | 4 | 4 | 3 |

`ROW_NUMBER()` нумерует каждую строку отдельно. `RANK()` даёт одинаковые места при равенстве, но оставляет пропуски. `DENSE_RANK()` продолжает нумерацию без пропусков.

> **На защите.** Я сохранил счета без снятий с помощью LEFT JOIN. В каждом отделении я составил отдельный рейтинг с помощью DENSE_RANK. Счета с одинаковым числом снятий делят одно место.

### 1.2. Анализ последовательности событий

**Задача.** Найти время между последовательными списаниями с одного счёта. В этой схеме у снятий и исходящих переводов заполнено поле `from_account_id`. У пополнений оно равно `NULL`.

~~~sql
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
~~~

`LAG(created_at)` получает время предыдущей операции в пределах счёта. Разность двух временных меток даёт интервал. Для первого списания предыдущей строки нет, поэтому и время предыдущего списания, и интервал равны `NULL`.

**Почему в сортировке два поля?** Если две операции имеют одинаковое время, первой обрабатывается операция с меньшим уникальным `transaction_id`. Интервал между такими записями равен нулю. Это позволяет отличить совпадение времени от отсутствия предыдущей операции.

**Результат для счёта № 1**

| Операция | Текущее списание | Предыдущее списание | Интервал |
|---:|---|---|---|
| 14 | 15.01.2025 19:05 | NULL | NULL |
| 18 | 18.01.2025 18:00 | 15.01.2025 19:05 | 2 дня 22:55 |
| 41 | 20.04.2025 21:00 | 18.01.2025 18:00 | 92 дня 03:00 |
| 35 | 03.05.2025 18:30 | 20.04.2025 21:00 | 12 дней 21:30 |
| 46 | 25.06.2025 20:00 | 03.05.2025 18:30 | 53 дня 01:30 |

> **На защите.** Я использовал LAG, чтобы получить время предыдущего списания по тому же счёту. Сортировка по времени и идентификатору однозначно задаёт последовательность событий. В результате сохранены все 22 списания.

### 1.3. Вклад отдельных операций

**Задача.** Рассчитать, какая доля всей снятой со счёта суммы приходится на каждое снятие наличных.

~~~sql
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
~~~

`SUM(amount) OVER (PARTITION BY from_account_id)` вычисляет общую сумму снятий по счёту. Доля равна сумме операции, умноженной на 100 и разделённой на итог по счёту. `ROUND` округляет результат до двух знаков. Сумма каждой операции по ограничениям таблицы положительна, поэтому знаменатель в каждой строке больше нуля.

| Счёт | Валюта | Снятие | Всего снято | Доля |
|---:|---|---:|---:|---:|
| 1 | RUB | 7 000 | 27 000 | 25,93% |
| 1 | RUB | 20 000 | 27 000 | 74,07% |
| 11 | RUB | 25 000 | 40 000 | 62,50% |
| 11 | RUB | 15 000 | 40 000 | 37,50% |
| 14 | USD | 300 | 300 | 100% |

**Чем отличается обычная группировка?**

~~~sql
SELECT from_account_id, SUM(amount)
FROM transactions
WHERE transaction_type = 'withdrawal'
GROUP BY from_account_id;
~~~

Этот запрос даёт одну строку на счёт. В частности, по счёту 11 будет виден только итог 40 000 ₽. Оконная сумма сохраняет обе операции и добавляет итог к каждой из них. В полном результате 12 строк на 12 снятий.

> **На защите.** Я применил SUM с OVER, чтобы в одной строке показать сумму конкретного снятия, общую сумму по счёту и процентный вклад операции.

## Часть 2. Обычные представления

[Исходный файл](part2_views.sql) создаёт три представления. Обычное представление `VIEW` хранит определение запроса. При чтении PostgreSQL вычисляет результат по исходным данным, доступным текущей транзакции.

### 2.1. Операционное представление

**Задача.** Дать сотруднику отделения единый реестр кредитных договоров. Таблица `loans` содержит сведения о договоре, `accounts` — номер счёта и валюту, `branches` — название отделения. Связи проходят по `account_id` и `branch_id`. У совместного счёта может быть несколько владельцев, но в реестре каждый договор встречается один раз.

~~~sql
CREATE OR REPLACE VIEW v_loan_register AS
SELECT l.contract_number, b.name AS branch_name, a.account_number,
       l.issued_at, l.principal, a.currency_code, l.term_months, l.status
FROM loans l
JOIN accounts a ON a.account_id = l.account_id
JOIN branches b ON b.branch_id = a.branch_id;

BEGIN;

SELECT * FROM v_loan_register WHERE contract_number = 'КД-2025-0001';

UPDATE loans SET status = 'overdue' WHERE contract_number = 'КД-2025-0001';

SELECT * FROM v_loan_register WHERE contract_number = 'КД-2025-0001';

ROLLBACK;
~~~

Для просмотра всего реестра достаточно выполнить `SELECT * FROM v_loan_register;`. Сотрудник увидит номер договора, отделение, номер счёта, дату выдачи, сумму, валюту, срок и статус.

| Этап | Статус договора КД-2025-0001 |
|---|---|
| До UPDATE | active |
| После UPDATE в той же транзакции | overdue |
| После ROLLBACK | active |

> **На защите.** Я изменил статус в таблице loans и сразу увидел новое значение через v_loan_register. Для обычного представления отдельная команда обновления не требуется.

### 2.2. Аналитическое представление

**Задача.** Сохранить расчёт из задания 1.3 в `v_withdrawal_shares`. Затем найти снятия, на которые приходится больше половины общей суммы по счёту, исключив счета с единственным снятием.

~~~sql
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

SELECT account_id, transaction_id, currency_code, amount, total_amount,
       share_pct, total_amount - amount AS other_withdrawals
FROM v_withdrawal_shares
WHERE amount * 2 > total_amount AND amount < total_amount
ORDER BY share_pct DESC, account_id;
~~~

Условие `amount * 2 > total_amount` проверяет долю до округления. Условие `amount < total_amount` гарантирует наличие других снятий, поскольку суммы положительны. Поле `other_withdrawals` показывает, сколько сняли в остальных операциях.

| Счёт | Снятие, ₽ | Всего, ₽ | Доля | Остальные снятия, ₽ |
|---:|---:|---:|---:|---:|
| 1 | 20 000 | 27 000 | 74,07% | 7 000 |
| 11 | 25 000 | 40 000 | 62,50% | 15 000 |

> **На защите.** Я сохранил расчёт долей в представлении. Во внешнем запросе отфильтровал крупные снятия и вычислил сумму остальных операций. При этом общий итог по счёту учитывает все его снятия.

### 2.3. Изменение данных через представление

**Задача.** Разрешить редактирование действующих кредитов через `v_active_loans` с проверкой, что после изменения договор останется действующим. Простое представление над одной таблицей без группировки и агрегатов в этом примере обновляется автоматически.

~~~sql
CREATE OR REPLACE VIEW v_active_loans AS
SELECT contract_number, term_months, interest_rate, status
FROM loans
WHERE status = 'active'
WITH CHECK OPTION;

BEGIN;

UPDATE v_active_loans SET term_months = term_months + 1
WHERE contract_number = 'КД-2025-0001'
RETURNING *;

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

SELECT contract_number, term_months, status
FROM loans WHERE contract_number = 'КД-2025-0001';

ROLLBACK;
~~~

| Этап | Срок, мес. | Статус |
|---|---:|---|
| Исходное состояние | 36 | active |
| Успешное продление | 37 | active |
| После отклонённой смены статуса | 37 | active |
| После ROLLBACK | 36 | active |

**Почему отклоняется статус paid?** Таблица `loans` допускает такое значение. Однако через представление с `WITH CHECK OPTION` можно добавлять и изменять только строки, которые после записи удовлетворяют условию `status = 'active'`. Без этой проверки смена статуса прошла бы успешно и договор исчез бы из представления, сохранившись в таблице.

Блок `DO ... EXCEPTION` перехватывает только ожидаемую ошибку с кодом `44000` и выводит уведомление. Если отказа не произошло, `RAISE EXCEPTION` сообщает, что проверка не пройдена.

> **На защите.** Продление срока разрешено, поскольку кредит остаётся действующим. WITH CHECK OPTION отклоняет смену статуса через представление. Проверка не запрещает менять статус напрямую в таблице loans.

## Часть 3. Материализованное представление

[Исходный файл](part3_materialized.sql) формирует ежемесячную статистику снятий по отделениям в `mv_monthly_withdrawals`. Для каждого месяца, отделения и валюты сохраняются число снятий и общая сумма.

~~~sql
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_monthly_withdrawals AS
SELECT DATE_TRUNC('month', t.created_at AT TIME ZONE 'Europe/Moscow')::date AS month_start,
       a.branch_id, a.currency_code,
       COUNT(*) AS withdrawal_count, SUM(t.amount) AS total_amount
FROM transactions t
JOIN accounts a ON a.account_id = t.from_account_id
WHERE t.transaction_type = 'withdrawal'
GROUP BY 1, 2, 3
WITH NO DATA;

REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;

SELECT m.month_start, b.name, m.currency_code, m.withdrawal_count, m.total_amount
FROM mv_monthly_withdrawals m
JOIN branches b ON b.branch_id = m.branch_id
ORDER BY m.month_start, m.branch_id, m.currency_code;
~~~

**Как определяется месяц?** Сначала `AT TIME ZONE 'Europe/Moscow'` переводит время операции в московское. Затем `DATE_TRUNC('month', ...)` приводит его к началу месяца, а `::date` оставляет дату.

| Дата операции | Начало месяца |
|---|---|
| 15.05.2025 | 01.05.2025 |
| 28.05.2025 | 01.05.2025 |
| 12.06.2025 | 01.06.2025 |

`GROUP BY 1, 2, 3` группирует по первым трём выражениям списка `SELECT`. Валюты разделены, поскольку складывать суммы в рублях и долларах без конвертации некорректно. Отделение определяется по счёту клиента. Фактическое место выдачи наличных в схеме не хранится.

**Результат отчёта**

| Месяц 2025 года | Отделение | Валюта | Снятий | Сумма |
|---|---|---|---:|---:|
| Январь | Центральное | RUB | 2 | 17 000 |
| Февраль | Невское | RUB | 1 | 30 000 |
| Март | Центральное | USD | 1 | 500 |
| Март | Волжское | RUB | 1 | 12 000 |
| Апрель | Центральное | RUB | 1 | 25 000 |
| Май | Центральное | RUB | 2 | 35 000 |
| Май | Невское | RUB | 1 | 10 000 |
| Май | Волжское | RUB | 1 | 60 000 |
| Июнь | Центральное | USD | 1 | 300 |
| Июнь | Невское | RUB | 1 | 5 000 |

**Зачем материализовать результат?** При каждом открытии отчёта по большому журналу пришлось бы заново соединять счета с операциями и группировать всю историю. Материализация переносит эту работу на момент обновления. Конструкция `WITH NO DATA` создаёт представление без начального заполнения. Первый `REFRESH` вычисляет данные и делает их доступными для чтения.

| Свойство | VIEW | MATERIALIZED VIEW |
|---|---|---|
| Хранит определение запроса | Да | Да |
| Хранит вычисленные строки на диске | Нет | Да |
| Что видно при чтении | Исходные данные, видимые в текущей транзакции | Результат последнего обновления |
| Нужен REFRESH | Нет | Да |
| Подходящий пример | Текущий статус кредита | Регулярный сводный отчёт |

> **На защите.** Руководители многократно просматривают один и тот же отчёт. Я сохранил готовые итоги, чтобы при каждом чтении не пересчитывать всю историю операций. За это приходится выделять место на диске и следить за актуальностью данных.

## Часть 4. Управление актуальностью данных

[Исходный файл](part4_refresh.sql) показывает, когда меняется сохранённый отчёт. В примере сумма снятия со счёта 12 за 10 июня 2025 года временно увеличивается на 500 ₽.

~~~sql
REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;

BEGIN;

SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';

UPDATE transactions SET amount = amount + 500
WHERE from_account_id = 12 AND transaction_type = 'withdrawal'
  AND created_at = TIMESTAMPTZ '2025-06-10 10:00:00+03'
RETURNING transaction_id, amount;

SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';

REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;

SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';

ROLLBACK;

SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';
~~~

**Контрольный пример для отделения «Невское» за июнь 2025 года**

| Этап | Сумма в журнале, ₽ | Сумма в отчёте, ₽ |
|---|---:|---:|
| До изменения | 5 000 | 5 000 |
| После UPDATE | 5 500 | 5 000 |
| После REFRESH | 5 500 | 5 500 |
| После ROLLBACK | 5 000 | 5 000 |

Внутри транзакции PostgreSQL видит исправленную операцию, но при чтении материализованного представления возвращает прежний итог. После `REFRESH` итог совпадает с журналом. Откат отменяет и исправление операции, и выполненное в той же транзакции обновление отчёта.

### Политика обновления

| Параметр | Решение |
|---|---|
| Допустимая задержка | До 24 часов |
| Периодичность | Ежедневно |
| Время | 06:00 по Москве после ночной загрузки |
| Способ | `REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;` |
| Дополнительное обновление | После опоздавшей загрузки или исправления истории, до выдачи отчёта |

Руководители используют статистику для утреннего планирования. Ежедневное обновление до начала работы даёт им данные за предыдущий день без пересчёта после каждого снятия. Для проверки текущего остатка при выдаче денег следует обращаться к `accounts`. Расписание предложено в рамках задания, автоматический запуск не настроен.

> **На защите.** Я показал, что изменение операции сразу видно в журнале, а сохранённый итог меняется только после REFRESH. Для утреннего отчёта допустима задержка до суток, поэтому я предложил обновлять его после ночной загрузки.

## Справочник SQL для защиты

| Конструкция | Назначение | Задание |
|---|---|---|
| `WITH` (CTE) | Задать именованный промежуточный результат | 1.1–1.3 |
| `LEFT JOIN` | Сохранить счета без подходящих операций | 1.1 |
| `CASE WHEN` | Вывести место только при наличии снятий | 1.1 |
| `DENSE_RANK()` | Присвоить места без пропусков | 1.1 |
| `OVER()` | Задать окно вычислений | 1.1–1.3 |
| `PARTITION BY` | Разделить строки по отделениям или счетам | 1.1–1.3 |
| `LAG()` | Получить значение из предыдущей строки | 1.2 |
| `SUM() OVER()` | Вычислить итог с сохранением отдельных операций | 1.3 |
| `CREATE OR REPLACE VIEW` | Создать или заменить обычное представление | 2.1–2.3 |
| `WITH CHECK OPTION` | Проверить видимость строки после записи через представление | 2.3 |
| `DO ... EXCEPTION` | Обработать ожидаемую ошибку | 2.3 |
| `DATE_TRUNC()` | Привести время к началу месяца | 3 |
| `CREATE MATERIALIZED VIEW` | Создать материализованное представление | 3 |
| `REFRESH MATERIALIZED VIEW` | Пересчитать сохранённые данные | 3–4 |
| `BEGIN` и `ROLLBACK` | Начать транзакцию и отменить изменения | 2, 4 |
