#pragma once

#include <functional>
#include <memory>
#include <unordered_set>

#include <boost/functional/hash.hpp>

namespace boost {

template <class Key, class Hash = boost::hash<Key>,
          class Pred = std::equal_to<Key>,
          class Alloc = std::allocator<Key>>
using unordered_set = std::unordered_set<Key, Hash, Pred, Alloc>;

}  // namespace boost
