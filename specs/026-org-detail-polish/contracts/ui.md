# UI Contract: Org Detail Polish

Each row states what the user sees with the document look on. With the look
off, every element looks as before feature 026 (FR-001).

| Element             | Look on                                                        |
|---------------------|----------------------------------------------------------------|
| List item with link | Underline starts at the link's first letter                    |
| Link text           | Link colour, underline, weight of the prose                    |
| Colon block         | Grey bar, unbroken; text default colour, 1.1, no background    |
| Inline code         | Orange monospace, 1.1, no background                           |
| Source block, table | As in feature 025                                              |
| User tag            | Lower-case grey text, tags joined by " · ", no box             |
| ATTACH, ARCHIVE     | Grey paperclip, grey archive box (text where icons can't show) |
| Target, point away  | Grey `↪`; tooltip shows the name                               |
| Target, point on it | `<<name>>` as typed, editable                                  |

## Configuration surface

| Name                                | Kind     | Default                  |
|-------------------------------------|----------|--------------------------|
| `my/org-document-look-tag-icons`    | variable | ATTACH, ARCHIVE icons    |
| `my/org-document-look-code-height`  | variable | 1.1                      |
| `C-c t v`                           | key      | Toggle the look (025)    |
