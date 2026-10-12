# Dating Loop profile catalog (shared with Android)

Source of truth: `VolunteersAppiOS/Features/Shared/Date/DatingProfileCatalog.swift`. Machine-readable copy: [`dating_loop_catalog.json`](dating_loop_catalog.json).

Android must use these strings **exactly** (same spelling, capitalization, `&`, and the `…` ellipsis character U+2026). They are stored as-is in `dating_profiles/{uid}` and compared as plain strings, e.g. for "interests in common" and for matching a prompt to its question.

## Limits

| Setting | Value |
| --- | --- |
| Interests per profile | 5 |
| Prompts per profile | 3 |
| Prompt answer length | 150 characters |
| Job title / school length | 60 characters |
| Comment length (`dating_comments`) | 300 characters |
| Age range (birthday picker and filter) | 18–99 |
| Super Likes per day | 1 |

## Relationship goals (`relationshipGoal`)

Store the value; show the emoji and title. Parse case-insensitively and ignore unknown values.

| Stored value | Title | Emoji |
| --- | --- | --- |
| `LONG_TERM` | Long-term partner | 💘 |
| `LONG_TERM_OPEN_TO_SHORT` | Long-term, open to short | 😍 |
| `SHORT_TERM_OPEN_TO_LONG` | Short-term, open to long | 🥂 |
| `SHORT_TERM` | Short-term fun | 🎉 |
| `NEW_FRIENDS` | New friends | 👋 |
| `FIGURING_OUT` | Still figuring it out | 🤔 |

## Interests (`interests`, 40 options, pick up to 5)

1. Volunteering
2. Community service
3. Mentoring
4. Environment
5. Education
6. Faith
7. Church
8. Health & wellness
9. Fitness
10. Running
11. Yoga
12. Hiking
13. Football
14. Basketball
15. Dancing
16. Music
17. Afrobeats
18. Karaoke
19. Movies
20. Comedy
21. Reading
22. Writing
23. Podcasts
24. Photography
25. Art
26. Fashion
27. Cooking
28. Foodie
29. Coffee
30. Travel
31. Road trips
32. Beach
33. Nature
34. Gardening
35. Pets
36. Gaming
37. Board games
38. Tech
39. Entrepreneurship
40. Languages

## Prompt questions (`prompts[].question`, 10 options, up to 3 per profile)

Each prompt is stored as a map `{ "question": <one of these>, "answer": <text> }`.

1. A cause I care about…
2. My favorite way to volunteer…
3. My ideal Sunday…
4. I'm happiest when…
5. The way to win me over…
6. Green flags I look for…
7. My simple pleasures…
8. Two truths and a lie…
9. I'm looking for someone who…
10. Together, we could…
