"""
    ProgramCounts(grammar::AbstractGrammar, max_size::Int; numtype=BigInt)

The number of programs of every type and every size up to `max_size`, computed once and reusable for many questions
about the same grammar: [`count_programs`](@ref) and [`count_programs_by_size`](@ref) take it in place of the grammar,
for a type or for a partial program.

The size of a program is its number of nodes (`length`). Constraints are *not* taken into account. The counts belong to
the grammar as it is now: build new ones after adding or removing rules.

# Fields
- `by_type[type][s]`: the number of programs of type `type` with exactly `s` nodes.
- `by_childtypes[types][s+1]`: the number of ways to fill children of the given types with exactly `s` nodes in total.
  It holds the child types of every rule and all their prefixes, so `by_childtypes[child_types(grammar, rule)][s]` is
  the number of programs with exactly `s` nodes that have `rule` at the root.

```jldoctest
julia> g = @csgrammar begin
           Real = 1 | 2
           Real = Real * Real
       end;

julia> counts = ProgramCounts(g, 5);

julia> count_programs(counts, :Real)
22

julia> count_programs(counts, :Real, max_size=3)
6

julia> count_programs(counts, RuleNode(3, [RuleNode(1), Hole(get_domain(g, :Real))])) # 1 * Real
6
```
"""
struct ProgramCounts{T<:Integer,G<:AbstractGrammar}
    grammar::G
    max_size::Int
    by_type::Dict{Symbol,Vector{T}}
    by_childtypes::Dict{Vector{Symbol},Vector{T}}
end

function ProgramCounts(grammar::AbstractGrammar, max_size::Int; numtype::Type{<:Integer}=BigInt)
    return _program_counts(grammar, max(max_size, 0), numtype)
end

# One pass over the sizes. Rules of the same shape have the same counts, so every shape is handled once. The child
# types are handled prefix by prefix, so each entry is a single sum: the last child's size against the rest.
function _program_counts(grammar::AbstractGrammar, max_size::Int, ::Type{T}) where {T<:Integer}
    shapes = Tuple{Symbol,Vector{Symbol},Int}[]
    for shape ∈ byshape(grammar)
        rule = findfirst(shape)
        push!(shapes, (return_type(grammar, rule), child_types(grammar, rule), count(shape)))
    end

    by_type = Dict{Symbol,Vector{T}}(type => zeros(T, max_size) for type ∈ nonterminals(grammar))
    by_childtypes = Dict{Vector{Symbol},Vector{T}}()
    for (_, childtypes, _) ∈ shapes, j ∈ 0:length(childtypes)
        get!(() -> zeros(T, max_size + 1), by_childtypes, childtypes[1:j])
    end
    if haskey(by_childtypes, Symbol[])
        by_childtypes[Symbol[]][1] = one(T)
    end
    prefixes = sort!(filter(!isempty, collect(keys(by_childtypes))); by=length)

    for size ∈ 1:max_size
        for (type, childtypes, n_rules) ∈ shapes
            # The rule itself takes up one node, the children the other `size - 1`.
            by_type[type][size] += n_rules * by_childtypes[childtypes][size]
        end
        for prefix ∈ prefixes
            by_childtypes[prefix][size+1] = _add_child(by_childtypes[prefix[1:end-1]], by_type[prefix[end]], size)
        end
    end
    return ProgramCounts{T,typeof(grammar)}(grammar, max_size, by_type, by_childtypes)
end

"""
    _add_child(siblings::Vector{T}, child::Vector{T}, size::Int)::T

The number of ways to fill some siblings and one more child with exactly `size` nodes in total, where `siblings[s+1]` is
the number of ways to fill the siblings with `s` nodes, and `child[s]` the number of programs of `s` nodes for the child.
"""
function _add_child(siblings::Vector{T}, child::Vector{T}, size::Int)::T where {T<:Integer}
    total = zero(T)
    for s ∈ 1:size
        (iszero(child[s]) || iszero(siblings[size-s+1])) && continue
        total += siblings[size-s+1] * child[s]
    end
    return total
end

"""
    count_programs(counts::ProgramCounts, program::Union{Symbol,AbstractRuleNode}; max_size=counts.max_size)

Counts the programs with at most `max_size` nodes, from precomputed [`ProgramCounts`](@ref): all programs of a type
(a `Symbol`), or all completions of a partial program.

In a partial program, a hole can be filled with any rule in its domain. The nodes that are already there count towards
the size. Constraints are *not* taken into account.
"""
function count_programs(
    counts::ProgramCounts{T},
    program::Union{Symbol,AbstractRuleNode};
    max_size::Int=counts.max_size
)::T where {T}
    if max_size > counts.max_size
        throw(ArgumentError("The counts go up to size $(counts.max_size), not up to $max_size."))
    end
    by_size = count_programs_by_size(counts, program)
    return sum(@view(by_size[1:max(max_size, 0)]); init=zero(T))
end

"""
    count_programs_by_size(counts::ProgramCounts, program::Union{Symbol,AbstractRuleNode})

Returns a vector `v` of length `counts.max_size`, where `v[s]` is the number of programs of a type (a `Symbol`), or of
completions of a partial program, with exactly `s` nodes. See [`count_programs`](@ref).
"""
function count_programs_by_size(counts::ProgramCounts{T}, type::Symbol)::Vector{T} where {T}
    _assert_symbol(counts.grammar, type)
    return copy(counts.by_type[type])
end

function count_programs_by_size(counts::ProgramCounts{T}, node::AbstractRuleNode)::Vector{T} where {T}
    by_size = zeros(T, counts.max_size)
    if !isuniform(node)
        # The children aren't known yet: any program with one of the hole's rules at the root.
        for rule ∈ findall(node.domain)
            by_size .+= @view counts.by_childtypes[child_types(counts.grammar, rule)][1:counts.max_size]
        end
        return by_size
    end
    # The children are known, and the same for every rule in the domain of a uniform hole.
    n_rules = node isa AbstractHole ? length(findall(node.domain)) : 1
    children = zeros(T, counts.max_size + 1)
    children[1] = one(T)
    # HerbCore's, not HerbSearch's `get_children` of a `CombineAddress` (bottom_up_iterator.jl)
    for child ∈ HerbCore.get_children(node)
        child_by_size = count_programs_by_size(counts, child)
        children = T[_add_child(children, child_by_size, s) for s ∈ 0:counts.max_size]
    end
    for s ∈ 1:counts.max_size
        by_size[s] = n_rules * children[s]
    end
    return by_size
end

"""
    count_programs(grammar::AbstractGrammar, start_symbol::Symbol; max_depth=nothing, max_size=nothing, numtype=BigInt)

Counts how many programs of type `start_symbol` a grammar holds, without enumerating them.
At least one of `max_depth` and `max_size` has to be given; providing both counts the
programs satisfying both bounds simultaneously.

`max_depth` is bounded the same way [`depth`](@ref) measures it, i.e. a single terminal has
depth 1. `max_size` is bounded the same way `length` measures it, i.e. the number of nodes
in the tree.

Constraints of a [`ContextSensitiveGrammar`](@ref) are *not* taken into account, so for a
constrained grammar the result is an upper bound on the number of programs an iterator
yields.

Counts grow doubly exponentially in the depth, which is why they are computed with `BigInt`
by default. Pass `numtype=Int` for speed if the result is known to fit, but note that
overflow is silent.

To count more than once for the same grammar, or to count the completions of a partial
program, use [`ProgramCounts`](@ref).

```jldoctest
julia> g = @csgrammar begin
           Real = 1 | 2
           Real = Real * Real
       end;

julia> count_programs(g, :Real, max_depth=2)
6

julia> count_programs(g, :Real, max_size=5)
22

julia> count_programs(g, :Real, max_depth=3, max_size=5)
22
```
"""
function count_programs(
    grammar::AbstractGrammar,
    start_symbol::Symbol;
    max_depth::Union{Int,Nothing}=nothing,
    max_size::Union{Int,Nothing}=nothing,
    numtype::Type{<:Integer}=BigInt
)::Integer
    _assert_symbol(grammar, start_symbol)
    if isnothing(max_depth) && isnothing(max_size)
        throw(ArgumentError("At least one of `max_depth` and `max_size` must be given, otherwise the number of programs is unbounded."))
    end

    if isnothing(max_size)
        return _count_by_depth(grammar, max_depth, numtype)[start_symbol]
    end
    return sum(
        count_programs_by_size(grammar, start_symbol, max_size; max_depth, numtype);
        init=zero(numtype)
    )
end

"""
    count_programs_by_size(grammar::AbstractGrammar, start_symbol::Symbol, max_size::Int; max_depth=nothing, numtype=BigInt)

Returns a vector `v` of length `max_size`, where `v[s]` is the number of programs of type
`start_symbol` consisting of exactly `s` nodes (and of depth at most `max_depth`, if given).
See [`count_programs`](@ref) for the conventions and caveats.

```jldoctest
julia> g = @csgrammar begin
           Real = 1 | 2
           Real = Real * Real
       end;

julia> count_programs_by_size(g, :Real, 5)
5-element Vector{BigInt}:
  2
  0
  4
  0
 16
```
"""
function count_programs_by_size(
    grammar::AbstractGrammar,
    start_symbol::Symbol,
    max_size::Int;
    max_depth::Union{Int,Nothing}=nothing,
    numtype::Type{<:Integer}=BigInt
)::Vector{<:Integer}
    _assert_symbol(grammar, start_symbol)
    max_size ≤ 0 && return zeros(numtype, 0)

    # A program of at most `max_size` nodes has depth at most `max_size`, so a larger depth
    # bound does not exclude anything. Without a depth bound, one pass over the sizes is enough.
    if isnothing(max_depth) || max_depth ≥ max_size
        return ProgramCounts(grammar, max_size; numtype).by_type[start_symbol]
    end
    max_depth ≤ 0 && return zeros(numtype, max_size)

    types = collect(keys(grammar.bytype))
    # `counts[type][s]` = number of programs of that type with exactly `s` nodes and a depth
    # of at most the depth of the current layer. The layer for depth 0 is all-zeros.
    counts = Dict(type => zeros(numtype, max_size) for type ∈ types)
    for _ ∈ 1:max_depth
        next = Dict(type => zeros(numtype, max_size) for type ∈ types)
        for type ∈ types, rule ∈ grammar[type]
            childtypes = child_types(grammar, rule)
            if isempty(childtypes)
                next[type][1] += one(numtype)
                continue
            end
            # The rule itself takes up one node, the children share the remaining budget.
            children_counts = _count_children(counts, childtypes, max_size - 1, numtype)
            for s ∈ eachindex(children_counts)
                next[type][s+1] += children_counts[s]
            end
        end
        counts = next
    end
    return counts[start_symbol]
end

"""
    _count_children(counts::Dict{Symbol,<:Vector}, childtypes::Vector{Symbol}, budget::Int, numtype)

Returns a vector `v` of length `budget`, where `v[s]` is the number of ways to fill the
`childtypes` with programs from `counts` such that they take up exactly `s` nodes in total.
This is the (truncated) convolution of the per-child counts.
"""
function _count_children(
    counts::Dict{Symbol,<:Vector},
    childtypes::Vector{Symbol},
    budget::Int,
    numtype::Type{<:Integer}
)::Vector{<:Integer}
    budget < length(childtypes) && return zeros(numtype, max(budget, 0))
    # `combined[s+1]` = number of ways to fill the children handled so far with `s` nodes.
    combined = zeros(numtype, budget + 1)
    combined[1] = one(numtype)
    for childtype ∈ childtypes
        child_counts = counts[childtype]
        next = zeros(numtype, budget + 1)
        for used ∈ 0:budget
            iszero(combined[used+1]) && continue
            for s ∈ 1:(budget-used)
                iszero(child_counts[s]) && continue
                next[used+s+1] += combined[used+1] * child_counts[s]
            end
        end
        combined = next
    end
    return combined[2:end]
end

"""
    _count_by_depth(grammar::AbstractGrammar, max_depth::Int, numtype)

Returns a dictionary mapping every type of the grammar to the number of programs of that
type with a depth of at most `max_depth`.
"""
function _count_by_depth(
    grammar::AbstractGrammar,
    max_depth::Int,
    numtype::Type{<:Integer}
)::Dict{Symbol,<:Integer}
    types = collect(keys(grammar.bytype))
    counts = Dict(type => zero(numtype) for type ∈ types)
    for _ ∈ 1:max_depth
        next = Dict(type => zero(numtype) for type ∈ types)
        for type ∈ types, rule ∈ grammar[type]
            # Every child is a program of at most the previous depth; terminals contribute
            # the empty product, i.e. one program.
            combinations = one(numtype)
            for childtype ∈ child_types(grammar, rule)
                combinations *= counts[childtype]
                iszero(combinations) && break
            end
            next[type] += combinations
        end
        counts = next
    end
    return counts
end

function _assert_symbol(grammar::AbstractGrammar, symbol::Symbol)
    if !haskey(grammar.bytype, symbol)
        throw(ArgumentError("The grammar has no rules for symbol :$symbol."))
    end
end
