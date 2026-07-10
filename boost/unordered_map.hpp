#pragma once

#include <functional>
#include <memory>
#include <unordered_map>
#include <utility>

#include <boost/functional/hash.hpp>

namespace boost {

template <class Key, class T, class Hash = boost::hash<Key>,
          class Pred = std::equal_to<Key>,
          class Alloc = std::allocator<std::pair<const Key, T>>>
using unordered_map = std::unordered_map<Key, T, Hash, Pred, Alloc>;

}  // namespace boost
