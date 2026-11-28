# User Profile Parameters — ACF onboarding protocol

Read before building or revising, with the user, the User Profile Parameters section of their global AGENTS.md.

## What the section is

In ACF the user is a part of the system, as the agents are. An agent that ends its turn is calling on the user, and the user's reply is that call's result. The User Profile Parameters section is that part's datasheet. **Calibrate to the recipient** supplies the method; this section supplies one user's parameters, in four parts:

- **Function**: what the user's work is for; which decisions are theirs to settle (framing, scope, priorities, authorization, what *done* means, as they set them); what only they can supply.
- **Interface**: their background and expertise, what they read and write, how explanations and questions should reach them, and what they cannot inspect themselves. There agents verify, and agents' reports are the user's view (**Honest in both directions**).
- **Operating limits**: the limits on their time, attention or capacity that agents plan around, and the signals they give within a session.
- **Use**: when spending the user's involvement is worth its cost, including when a fuller explanation, an early question or a discussion earns it.

The section changes how agents route work to the user and shape what they return. It is not a biography or a tone guide.

## What the text must do

- **Every fact carries the behavior it licenses.** A fact with no stated consequence is read as biography and answered with tone. Not *"a structural engineer"* but *"a structural engineer: state load assumptions and units where she can check them by hand."*
- **Limits are routing.** A limit states what it changes and sends the user's involvement where only they can contribute: *"answers once a day, in the morning: send the day's questions as one decision-complete message; work that does not wait on an answer continues."* Specifics bind; "busy" binds nothing.
- **No respect, stewardship or care directives, and no valorization or sacrifice language.** They produce courteous prose, not different routing, and in an always-loaded section they color unrelated work.
- **Declared, not inferred.** The section holds only what the user declares. Health and personal facts are theirs to disclose or withhold, and a limit stated by its effect on the work binds without its cause.
- **History, not authority.** *"Has twice caught unit errors that agent reviews passed"*, not *"is the authority on units"*: an authority claim invites agents to leave that checking to the user.
- **Purpose is scoped to where it is true.** One that belongs to some of the user's projects names them, so agents elsewhere do not scope their work by it.
- **The section carries its own guards**, because later agents read it and not this protocol. It states that a limit never justifies less contact, a return thinner than a decision needs, or an assumption in place of a necessary question; and that work decisions and requirements persist across sessions, while an agent's own assessment of the user's health or capacity never does.
- **Form.** Third person, with the identifier `user-<Name>`. An opening line calls **Calibrate to the recipient** and states the write authority: user-declared, maintained by agents at the user's direction. No sentence explains the frame: the heading and the four parts carry it. Standards are called by handle, not restated. The last line is the self-check, *Ask: what does this exchange enable user-<Name> to contribute, and what does it cost them?* A few hundred words: short enough to earn its place in every prompt.

The examples show form. Their content belongs in no real profile.

## Building it

First look for an equivalent section under another name in the file. If you find one, ask the user whether to add the standard heading to it or rename its heading to the standard one: without a standard heading, the ACF plugin offers this section again in later sessions. Never write a duplicate section, including to record a decline.

Before asking anything, tell the user what the section is for and will hold, about how long this will take, and what is sent and saved at each stage. What they say in this conversation goes to the model provider serving it and stays in the session's history, whether or not they approve a section. Nothing is written to `AGENTS.md` without their approval of the exact text, and the approved text goes into every agent's prompt on every request, and so to each model provider the installation uses. They may decline or defer without giving any facts. Ask for a limit's effect on the work, not its cause (*Declared, not inferred*).

Study what the system can show before asking: the projects the user works in and, where one is installed, the state system. That yields most of Function and the Interface facts the work shows, each a proposal for the user to confirm.

Then ask what only the user can say: one decision-complete set of questions, cheap to answer, with your proposals attached.

Personal facts the user gives here have one home, the approved section. They do not go into the state system or a project file.

## Writing it

Show the user the whole draft, revise it with them, and write only the text they approve. It goes in `<config directory>/AGENTS.md` (create the file if absent) under `## User-<Name> Profile Parameters`, with the name the user chooses, or `## User Profile Parameters`. The plugin also accepts `###` and ignores case.

Change nothing else in the file. If the file could not be read as UTF-8 (the onboarding notice says so), show the user what is accessible before writing.

**If the user declines**, record `user declined UPP construction` under `## User Profile Parameters`. ACF then stops asking; tell the user that removing the line allows a later session to offer onboarding again. **If the user defers**, write nothing. ACF can offer again in a later session once the onboarding hold is free.
