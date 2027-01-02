import 'template.dart';

/// Templates the app comes with. They are not in the vault: one is written
/// there only when it is customised, and the copy then stands in its place.
/// A note's text is edited as plain words, so these have labels, not headings.
class Starter extends Template {
  const Starter(String name, this.about, String text) : super(name, '', text);
  final String about;
}

const starters = [
  Starter('Meeting notes', 'Who, points, decisions and follow-ups', '''
---
title: "Meeting {{date:D MMM YYYY}}"
---
Who:

Discussed:

Decided:

- [ ] Send the notes to everyone
- [ ] Fix the next meeting
'''),
  Starter('Daily review', 'The day, and three things for tomorrow', '''
---
title: "Daily review {{date:D MMM YYYY}}"
---
What went well:

What I learned:

What to do better:

- [ ] Tomorrow, first:
- [ ] Tomorrow, second:
- [ ] Tomorrow, third:
'''),
  Starter('Weekly review', 'What is finished, pending and next', '''
---
title: "Weekly review {{date:D MMM YYYY}}"
---
Finished this week:

Still pending, and why:

Focus for next week:

- [ ] Clear the Inbox
- [ ] Look at the sticky notes for renewals
- [ ] Look at next week in the calendar
'''),
  Starter('Project plan', 'The outcome, the reason and first steps', '''
---
title: "Project plan"
---
Outcome I want:

Why it matters:

Who is involved:

What could go wrong:

- [ ] Write down the first three steps
- [ ] Set a date to finish by
- [ ] Tell those who are involved
'''),
  Starter('Book or article notes', 'The main idea, quotes and how to use it', '''
---
title: "Notes on a book"
---
Author:

Main idea:

Quotes, with page numbers:

How I will use it:
'''),
  Starter('Study or pravachan notes', 'Source, main points, words and questions', '''
---
title: "Study notes {{date:D MMM YYYY}}"
---
Speaker or text:

Main points:

Words to look up:

Questions to ask:
'''),
  Starter('Trip plan', 'Travel, stay, places and what to pack', '''
---
title: "Trip plan"
---
Dates:

Travel:

Stay:

Places to see:

Who is coming:

- [ ] Book tickets
- [ ] Book the stay
- [ ] Carry ID
- [ ] Pack medicines
- [ ] Pack chargers
'''),
  Starter('Decision', 'Options, what I chose and why', '''
---
title: "Decision {{date:D MMM YYYY}}"
---
What I must decide:

Options:

For and against each:

What I chose, and why:

- [ ] Look at this again in three months
'''),
];
