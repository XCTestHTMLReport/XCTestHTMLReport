# The name of an `Arguments` node is not quite the description of the argument

`activities` has the description of each value as the test gave it. The name of
the `Arguments` node in `tests` is those descriptions, joined with `, `, with two
changes. Checked with Xcode 27.1, for 34 kinds of white space and control
characters at the start, in the middle, at the end and alone (#660):

| In the description | In the name |
| --- | --- |
| a line feed, `\n` | one space, for each of them |
| `\r\n` | `\r` and a space |
| spaces, tabs, `\r`, leading and trailing ones, any other Unicode space | unchanged |
| more than 256 characters, all values joined | the first 256 |

So white space must not be collapsed before the two are compared: `"a b"`,
`"a  b"` and `"a\tb"` are three arguments with three nodes. Replace line feeds by
scalar, because Swift takes `\r\n` for one character.

**`"a b"` and `"a\nb"` have two nodes with the same name.** Nodes with the same
name are in the order in which their arguments first ran, which the activities
tell. This held for all 600 such names in five bundles: parallel, serialized,
repeated and merged. It does not follow the text or the URL.

Other versions of `xcresulttool` may write the names in another way. So the
reader takes a name as it is only if both documents have as many runs with it,
and drops the order of the nodes if the results contradict it.

**A long name is cut before its line feeds are replaced, and by the characters of
Swift** (#670): `\r\n`, `e\u{301}` and a family emoji are one each. So a name can
have more than 256 scalars, and two values of 200 characters are cut as well.
Descriptions that begin alike then have nodes with the same name, in the order of
the first runs too: no exception among the more than 900 names that could be
checked in 20 bundles.

If a node has a longer name, the tool does not cut them, so do not cut the
descriptions either. If the numbers of runs differ, do not use the cut name at
all: with a run missing, nothing tells which of the nodes is whose.
