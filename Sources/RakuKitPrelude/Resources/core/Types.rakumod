# Types of the core that are written in the language, loaded when the
# interpreter starts.
#
# A type whose values are decided by code, a subset, cannot be made by the
# interpreter itself: its condition has to be code of the language.

# The integers that are not negative. The type object passes, as an
# undefined value passes the type it was made of.
subset UInt of Int where { !$_.defined || $_ >= 0 };
