-- Ticket lines, one row per product on a ticket.
-- ticket_line_id is a readable key built from the natural key
-- (ticket_id, line_number): a ticket never has more than 999 lines.
SELECT
    ticket_id * 1000 + line_number AS ticket_line_id,
    ticket_id,
    line_number,
    product_id,
    quantity,
    unit_price,
    discount_rate,
    line_amount,
    _source_file AS source_file,
    _loaded_at AS loaded_at
FROM {{ source('pos', 'ticket_lines') }}
