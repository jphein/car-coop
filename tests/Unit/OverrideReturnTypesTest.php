<?php

namespace App\Tests\Unit;

use PHPUnit\Framework\TestCase;

/**
 * An app method that overrides a library method whose return type is only documented (a "@return" in its docblock,
 * no native type) must state its own: a native return type, or a "@return" of its own. Without one, Symfony's
 * DebugClassLoader reports a "might add a native return type" deprecation, and the Symfony 7.4 bump (docs/SYMFONY-7.4.md,
 * step 2) starts from zero of the app's own deprecations.
 */
final class OverrideReturnTypesTest extends TestCase
{
    public function testEveryOverrideOfADocumentedLibraryReturnTypeStatesItsOwn(): void
    {
        $src = \dirname(__DIR__, 2).'/src';
        $checked = 0;
        $missing = [];

        $files = new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator($src, \FilesystemIterator::SKIP_DOTS));
        foreach ($files as $file) {
            if ('php' !== $file->getExtension()) {
                continue;
            }
            $class = 'App\\'.str_replace(['/', '.php'], ['\\', ''], substr($file->getPathname(), \strlen($src) + 1));
            if (!class_exists($class) && !interface_exists($class) && !trait_exists($class)) {
                continue;
            }
            ++$checked;
            foreach ((new \ReflectionClass($class))->getMethods() as $method) {
                if ($method->getDeclaringClass()->getName() !== $class || $method->isConstructor()) {
                    continue;
                }
                foreach ($this->libraryPrototypes($method) as $prototype) {
                    if ($prototype->hasReturnType() || !preg_match('/@return\s/', (string) $prototype->getDocComment())) {
                        continue;
                    }
                    if (!$method->hasReturnType() && !preg_match('/@return\s/', (string) $method->getDocComment())) {
                        $missing[] = \sprintf('%s::%s() overrides %s::%s()', $class, $method->getName(), $prototype->getDeclaringClass()->getName(), $prototype->getName());
                    }
                    break;
                }
            }
        }

        self::assertGreaterThan(50, $checked, 'control: the scan loaded the app\'s classes');
        self::assertSame([], array_values(array_unique($missing)));
    }

    /** @return iterable<\ReflectionMethod> the same-named methods of the library classes and interfaces above this one */
    private function libraryPrototypes(\ReflectionMethod $method): iterable
    {
        $class = $method->getDeclaringClass();
        $above = $class->getInterfaces();
        for ($parent = $class->getParentClass(); false !== $parent; $parent = $parent->getParentClass()) {
            $above[] = $parent;
        }
        foreach ($above as $type) {
            if (str_starts_with($type->getName(), 'App\\') || !$type->hasMethod($method->getName())) {
                continue;
            }
            $prototype = $type->getMethod($method->getName());
            if ($prototype->getDeclaringClass()->getName() === $type->getName()) {
                yield $prototype;
            }
        }
    }
}
