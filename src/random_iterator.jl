"""
    rand_with_constraints!(solver::Solver, path::Vector{Int}; max_dead_ends::Int=1000)

Fills the holes at and below `path` with random rules and returns the resulting tree.
If a hole has no feasible rule left, the most recent choice is undone and another rule is tried.
Returns `nothing` if there is no program that satisfies the constraints and the limits of the solver,
or if none was found after undoing `max_dead_ends` choices.
In that case, the caller is responsible for restoring the state of the solver.
"""
function rand_with_constraints!(solver::Solver,path::Vector{Int}; max_dead_ends::Int=1000)
    isfeasible(solver) || return nothing
    skeleton = get_node_at_location(solver,path)
    return _rand_with_constraints!(skeleton, solver, path, mindepth_map(get_grammar(solver)), get_max_depth(solver) - length(path), Ref(max_dead_ends))
end

function _rand_with_constraints!(skeleton::AbstractRuleNode,solver::Solver,path::Vector{Int},dmap::AbstractVector{Int}, remaining_depth::Int=10, dead_ends_left::Ref{Int}=Ref(1000))
    hole_path = _path_to_first_hole(skeleton, path)
    isnothing(hole_path) && return get_tree(solver)
    hole = get_hole_at_location(solver, hole_path)
    @assert !isfilled(hole)

    # TODO : probabilistic grammars support
    depth_at_hole = remaining_depth - (length(hole_path) - length(path))
    rules = shuffle!(filter(r -> dmap[r] ≤ depth_at_hole, findall(hole.domain)))
    for rule_index ∈ rules
        state = save_state!(solver)
        remove_all_but!(solver, hole_path, rule_index)
        if isfeasible(solver)
            # fill the remaining holes, which may turn out to be impossible with this rule
            program = _rand_with_constraints!(get_node_at_location(solver, path), solver, path, dmap, remaining_depth, dead_ends_left)
            isnothing(program) || return program
        end
        load_state!(solver, state)
        dead_ends_left[] -= 1
        dead_ends_left[] > 0 || return nothing
    end
    return nothing
end

# Returns the path to the first hole in depth-first order, or `nothing` if there are no holes
_path_to_first_hole(::AbstractHole, path::Vector{Int}) = path
function _path_to_first_hole(node::RuleNode, path::Vector{Int})
    for (i, child) ∈ enumerate(node.children)
        hole_path = _path_to_first_hole(child, [path; i])
        isnothing(hole_path) || return hole_path
    end
    return nothing
end


@programiterator RandomSearchIterator(
    path::Vector{Int} = Vector{Int}()
    # TODO: Maybe limit number of iterations
)

Base.IteratorSize(::RandomSearchIterator) = Base.SizeUnknown()
Base.eltype(::RandomSearchIterator) = RuleNode

# Ends the iteration and restores the solver if no program was found
function _next_random_program!(iter::RandomSearchIterator, solver_state::SolverState)
    program = rand_with_constraints!(get_solver(iter), iter.path)
    if isnothing(program)
        load_state!(get_solver(iter), solver_state)
        return nothing
    end
    return program, solver_state
end

function Base.iterate(iter::RandomSearchIterator)
    solver_state = save_state!(get_solver(iter)) #TODO: if this is the last iteration, don't save the state
    return _next_random_program!(iter, solver_state)
end

function Base.iterate(iter::RandomSearchIterator, solver_state::SolverState)
    load_state!(get_solver(iter), solver_state)
    solver_state = save_state!(get_solver(iter)) #TODO: if this is the last iteration, don't save the state
    return _next_random_program!(iter, solver_state)
end
