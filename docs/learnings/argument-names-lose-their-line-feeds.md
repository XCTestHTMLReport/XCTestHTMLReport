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
| more than 256 characters | the first 256 |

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
