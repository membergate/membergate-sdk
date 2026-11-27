<?php

declare(strict_types=1);

namespace Membergate\Api;

/**
 * An argument the SDK cannot send: missing, of the wrong type, unnamed, or
 * duplicated.  Thrown before anything is sent.
 */
class ArgumentException extends \InvalidArgumentException
{
}
